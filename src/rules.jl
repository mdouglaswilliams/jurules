# Compiling rules into the network.

function alpha_memory!(env, relation::Symbol, arity::Int,
                       consts::Vector{Pair{Int,Any}}, intra::Vector{IntraTest})
    key = (relation, arity, Tuple(consts), Tuple((t.a, t.b) for t in intra))
    m = get(env.alpha, key, nothing)
    m === nothing || return m
    m = AlphaMemory(relation, arity, consts, intra, Fact[], Any[])
    for f in sort!([f for f in values(env.facts) if f.relation === relation]; by = f -> f.id)
        if alpha_matches(m, f)
            push!(m.items, f)
            push!(f.alpha_mems, m)
        end
    end
    env.alpha[key] = m
    push!(get!(env.alpha_by_relation, relation, AlphaMemory[]), m)
    return m
end

# Returns (alpha memory, join tests, new bindings).
function compile_pattern(env, pat::Pattern, vars::Dict{Symbol,Tuple{Int,Int}},
                         level::Int, negated::Bool)
    rel = pat.relation
    tmpl = get(env.templates, rel, nothing)
    fields = Pair{Int,Any}[]
    if !isempty(pat.slots)
        tmpl === nothing && throw(ArgumentError(
            "pattern $rel uses slot names but no template $rel is defined; define it first with deftemplate!"))
        for (s, v) in pat.slots
            i = get(tmpl.index, s, 0)
            i == 0 && throw(ArgumentError("template $rel has no slot $s"))
            push!(fields, i => v)
        end
        arity = length(tmpl.slots)
    elseif tmpl !== nothing
        isempty(pat.args) || throw(ArgumentError(
            "$rel is a template; match its slots by name, e.g. $rel(slot = value)"))
        arity = length(tmpl.slots)
    else
        for (i, v) in enumerate(pat.args)
            push!(fields, i => v)
        end
        arity = length(pat.args)
    end

    consts = Pair{Int,Any}[]
    intra = IntraTest[]
    tests = JoinTest[]
    binds = Pair{Symbol,Tuple{Int,Int}}[]
    seen = Dict{Symbol,Int}()
    for (i, v) in fields
        if v isa Wildcard
            continue
        elseif v isa Var
            s = v.name
            if haskey(vars, s)
                lv, lf = vars[s]
                push!(tests, JoinTest(i, lv, lf))
            elseif haskey(seen, s)
                push!(intra, IntraTest(seen[s], i))
            else
                seen[s] = i
                negated || push!(binds, s => (level, i))
            end
        else
            push!(consts, i => v)
        end
    end
    sort!(consts; by = first)
    return alpha_memory!(env, rel, arity, consts, intra), tests, binds
end

function compile_rule!(env, rule::Rule)
    vars = rule.vars
    parent::BetaNode = rule.root
    level = 0
    for c in rule.conditions
        level += 1
        node = if c isa Pattern || c isa Pair
            factvar, pat = c isa Pair ? (first(c), last(c)) : (nothing, c)
            (factvar isa Union{Symbol,Nothing} && pat isa Pattern) || throw(ArgumentError(
                "fact-address bindings must look like :name => Pattern(...), got $(repr(c))"))
            alpha, tests, binds = compile_pattern(env, pat, vars, level, false)
            for (s, loc) in binds
                vars[s] = loc
            end
            if factvar !== nothing
                haskey(vars, factvar) && throw(ArgumentError(
                    "rule $(rule.name): variable $factvar is already bound"))
                vars[factvar] = (level, 0)
            end
            JoinNode(level, parent, nothing, alpha, tests, Token[])
        elseif c isa Not
            alpha, tests, _ = compile_pattern(env, c.pattern, vars, level, true)
            NegativeNode(level, parent, nothing, alpha, tests, Token[])
        elseif c isa TestCE
            TestNode(level, parent, nothing, c.f, copy(vars), Token[])
        else
            throw(ArgumentError("rule $(rule.name): unsupported condition $(repr(c))"))
        end
        parent.child = node
        push!(rule.nodes, node)
        parent = node
    end
    terminal = TerminalNode(level + 1, parent, rule, Token[])
    parent.child = terminal
    rule.terminal = terminal
    return rule
end

# Hook the rule's nodes into their alpha memories. Nodes are added in rule order
# with pushfirst!, so later (descendant) nodes come first in each memory's
# successor list; this keeps a fact that matches two patterns of one rule from
# producing duplicate tokens.
function attach_rule!(rule::Rule)
    for n in rule.nodes
        n isa Union{JoinNode,NegativeNode} && pushfirst!(n.alpha.successors, n)
    end
end

function detach_rule!(env, rule::Rule)
    for t in copy(rule.root.memory[1].children)
        delete_token!(env, t)
    end
    for n in rule.nodes
        n isa Union{JoinNode,NegativeNode} && _remove!(n.alpha.successors, n)
    end
end

# Drop every instantiation of a rule and rebuild its matches from working memory.
function reseed_rule!(env, rule::Rule)
    root = rule.root.memory[1]
    for t in copy(root.children)
        delete_token!(env, t)
    end
    left_activate!(env, rule.root.child, root)
end

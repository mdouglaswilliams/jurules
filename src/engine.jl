# The environment and its public API.

"""
    FactSpec(relation, args...; slots...)

A fact description stored by [`deffacts!`](@ref) and asserted on [`reset!`](@ref).
The arguments are the same as for [`assert!`](@ref).
"""
struct FactSpec
    relation::Symbol
    args::Vector{Any}
    slots::Vector{Pair{Symbol,Any}}
    FactSpec(relation::Symbol, args...; slots...) =
        new(relation, Any[args...], Pair{Symbol,Any}[k => v for (k, v) in slots])
end

"""
    Environment(; strategy = :depth)

A rules engine instance: templates, rules, deffacts, working memory and the
agenda. `strategy` is the conflict-resolution strategy, `:depth` (newest
activations first) or `:breadth` (oldest first); salience always comes first.
"""
mutable struct Environment
    templates::Dict{Symbol,Template}
    rules::Vector{Rule}
    deffacts::Vector{Pair{Symbol,Vector{FactSpec}}}
    facts::Dict{Int,Fact}
    fact_index::Dict{Any,Fact}
    next_fact_id::Int
    alpha::Dict{Any,AlphaMemory}
    alpha_by_relation::Dict{Symbol,Vector{AlphaMemory}}
    agenda::Vector{Activation}
    timetag::Int
    strategy::Symbol
    halted::Bool
    function Environment(; strategy::Symbol = :depth)
        _check_strategy(strategy)
        new(Dict{Symbol,Template}(), Rule[], Pair{Symbol,Vector{FactSpec}}[],
            Dict{Int,Fact}(), Dict{Any,Fact}(), 1,
            Dict{Any,AlphaMemory}(), Dict{Symbol,Vector{AlphaMemory}}(),
            Activation[], 0, strategy, false)
    end
end

_check_strategy(s::Symbol) = s in STRATEGIES ||
    throw(ArgumentError("unknown strategy $s; expected one of $(STRATEGIES)"))

"""
    set_strategy!(env, strategy::Symbol)

Set the conflict-resolution strategy (`:depth` or `:breadth`).
"""
set_strategy!(env::Environment, s::Symbol) = (_check_strategy(s); env.strategy = s; env)

# ---- templates ----

"""
    deftemplate!(env, name, slots...)

Define a template. Each slot is a `Symbol`, or `slot => default` for a slot
with a default value (otherwise the default is `nothing`). A template can't be
redefined while facts or rules use it.
"""
function deftemplate!(env::Environment, name::Symbol, slots...)
    names = Symbol[]
    defaults = Any[]
    for s in slots
        if s isa Symbol
            push!(names, s); push!(defaults, nothing)
        elseif s isa Pair && first(s) isa Symbol
            push!(names, first(s)); push!(defaults, last(s))
        else
            throw(ArgumentError("template slot must be a Symbol or slot => default, got $(repr(s))"))
        end
    end
    if _relation_in_use(env, name)
        throw(ArgumentError("can't define template $name: facts or rules already use $name"))
    end
    t = Template(name, names, defaults)
    env.templates[name] = t
    return t
end

_relation_in_use(env::Environment, rel::Symbol) =
    any(f -> f.relation === rel, values(env.facts)) ||
    any(m -> !isempty(m.successors), get(env.alpha_by_relation, rel, AlphaMemory[]))

# ---- working memory ----

"""
    assert!(env, relation, args...; slots...) -> Union{Fact,Nothing}
    assert!(env, spec::FactSpec)

Add a fact to working memory and update the agenda. For a template, give slot
values by keyword; slots you leave out take their defaults. Without a
template, the positional arguments form an ordered fact.

Returns the new [`Fact`](@ref), or `nothing` if an identical fact already
exists (duplicates are ignored, as in CLIPS).
"""
function assert!(env::Environment, relation::Symbol, args...; slots...)
    tmpl = get(env.templates, relation, nothing)
    if tmpl === nothing
        isempty(slots) || throw(ArgumentError(
            "no template named $relation; define one with deftemplate! to use slot names"))
        values = Any[args...]
    else
        isempty(args) || throw(ArgumentError(
            "$relation is a template; give its slots by name, e.g. $relation(slot = value)"))
        values = copy(tmpl.defaults)
        for (s, v) in slots
            i = get(tmpl.index, s, 0)
            i == 0 && throw(ArgumentError("template $relation has no slot $s"))
            values[i] = v
        end
    end
    return _assert_values!(env, relation, tmpl, values)
end

assert!(env::Environment, spec::FactSpec) =
    assert!(env, spec.relation, spec.args...; spec.slots...)

function _assert_values!(env::Environment, relation::Symbol, tmpl, values::Vector{Any})
    key = _fact_key(relation, values)
    haskey(env.fact_index, key) && return nothing
    f = Fact(env.next_fact_id, relation, tmpl, values)
    env.next_fact_id += 1
    env.facts[f.id] = f
    env.fact_index[key] = f
    propagate_assert!(env, f)
    return f
end

"""
    retract!(env, fact::Fact) -> Bool
    retract!(env, id::Integer) -> Bool

Remove a fact from working memory and withdraw the activations that depended
on it. Returns `false` if the fact was already gone.
"""
function retract!(env::Environment, f::Fact)
    f.live || return false
    get(env.facts, f.id, nothing) === f || return false
    f.live = false
    delete!(env.facts, f.id)
    delete!(env.fact_index, _fact_key(f.relation, f.values))
    propagate_retract!(env, f)
    return true
end

function retract!(env::Environment, id::Integer)
    f = get(env.facts, id, nothing)
    return f === nothing ? false : retract!(env, f)
end

"""
    modify!(env, fact::Fact; slots...) -> Union{Fact,Nothing}

Change slots of a template fact. As in CLIPS, the old fact is retracted and a
new one with a new fact index is asserted. Returns the new fact, or `nothing`
if it duplicates an existing fact.
"""
function modify!(env::Environment, f::Fact; slots...)
    f.live || throw(ArgumentError("fact f-$(f.id) has been retracted"))
    tmpl = f.template
    tmpl === nothing && throw(ArgumentError(
        "modify! needs a template fact; ($(f.relation) ...) is ordered"))
    values = copy(f.values)
    for (s, v) in slots
        i = get(tmpl.index, s, 0)
        i == 0 && throw(ArgumentError("template $(f.relation) has no slot $s"))
        values[i] = v
    end
    retract!(env, f)
    return _assert_values!(env, f.relation, tmpl, values)
end

"""
    facts(env) -> Vector{Fact}
    facts(env, relation::Symbol) -> Vector{Fact}

The facts in working memory, ordered by fact index, optionally only those of
one relation.
"""
facts(env::Environment) = sort!(collect(values(env.facts)); by = f -> f.id)
facts(env::Environment, relation::Symbol) = filter!(f -> f.relation === relation, facts(env))

# ---- deffacts ----

"""
    deffacts!(env, name, specs)

Register a named group of facts ([`FactSpec`](@ref)s) that [`reset!`](@ref)
asserts. Defining a group with an existing name replaces it.
"""
function deffacts!(env::Environment, name::Symbol, specs::AbstractVector)
    v = FactSpec[s for s in specs]
    i = findfirst(p -> first(p) === name, env.deffacts)
    if i === nothing
        push!(env.deffacts, name => v)
    else
        env.deffacts[i] = name => v
    end
    return name
end

# ---- rules ----

"""
    defrule!(env, name, conditions, action; salience = 0) -> Rule

Define a rule. `conditions` is a vector of [`Pattern`](@ref)s,
`:var => Pattern(...)` fact-address bindings, [`Not`](@ref)s and
[`TestCE`](@ref)s, matched in order. `action(engine, m::Match)` runs when the
rule fires. A rule with the same name is replaced. Existing facts are matched
right away.
"""
function defrule!(env::Environment, name::Symbol, conditions::AbstractVector, action;
                   salience::Integer = 0)
    rule = Rule(name, Int(salience), Any[conditions...], action,
                Dict{Symbol,Tuple{Int,Int}}(), RootNode(Token[], nothing), BetaNode[], nothing)
    root = root_token(rule.root)
    compile_rule!(env, rule)
    undefrule!(env, name)
    attach_rule!(rule)
    push!(env.rules, rule)
    left_activate!(env, rule.root.child, root)
    return rule
end

"""
    undefrule!(env, name) -> Bool

Remove a rule and its activations. Returns `false` if there was no such rule.
"""
function undefrule!(env::Environment, name::Symbol)
    i = findfirst(r -> r.name === name, env.rules)
    i === nothing && return false
    detach_rule!(env, env.rules[i])
    deleteat!(env.rules, i)
    return true
end

"""
    rules(env) -> Vector{Rule}

The rules defined in `env`, in definition order.
"""
rules(env::Environment) = copy(env.rules)

# ---- agenda and execution ----

"""
    agenda(env) -> Vector{Activation}

The pending activations, in the order they would fire.
"""
agenda(env::Environment) =
    sort(env.agenda; by = a -> _priority(a, env.strategy), rev = true)

"""
    run!(env; limit = nothing, trace = false) -> Int

Fire activations until the agenda is empty, `limit` rules have fired, or a
rule calls [`halt!`](@ref). Each activation fires at most once (refraction).
With `trace = true`, print each firing. Returns the number of rules fired.
"""
function run!(env::Environment; limit::Union{Integer,Nothing} = nothing, trace::Bool = false)
    env.halted = false
    fired = 0
    while !env.halted && !isempty(env.agenda) && (limit === nothing || fired < limit)
        i = _select(env.agenda, env.strategy)
        act = env.agenda[i]
        deleteat!(env.agenda, i)
        act.token.activation = nothing
        fired += 1
        trace && println("FIRE ", fired, " ", act)
        act.rule.action(env, Match(act))
    end
    return fired
end

"""
    halt!(env)

Stop [`run!`](@ref) after the current rule's action finishes.
"""
halt!(env::Environment) = (env.halted = true; nothing)

"""
    reset!(env)

Retract all facts, restart fact numbering at 1, rebuild activations for rules
that need no facts (for example rules with only `not` or `test` conditions),
then assert every [`deffacts!`](@ref) group in definition order.
"""
function reset!(env::Environment)
    for f in facts(env)
        retract!(env, f)
    end
    env.next_fact_id = 1
    env.halted = false
    for r in env.rules
        reseed_rule!(env, r)
    end
    for (_, specs) in env.deffacts, s in specs
        assert!(env, s)
    end
    return env
end

"""
    clear!(env)

Remove everything: templates, rules, deffacts, facts and activations.
"""
function clear!(env::Environment)
    fresh = Environment(; strategy = env.strategy)
    for name in fieldnames(Environment)
        setfield!(env, name, getfield(fresh, name))
    end
    return env
end

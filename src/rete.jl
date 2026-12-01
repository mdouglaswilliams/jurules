# Rete network: alpha memories, beta nodes, tokens, and propagation.
#
# Each rule compiles to a chain of beta nodes (one per conditional element)
# ending in a TerminalNode. Alpha memories are shared between rules. Every node
# stores the tokens it produced; tokens form a tree rooted at the rule's root
# token so that retracting a fact removes everything derived from it.

"Equality test between a slot of the incoming fact and an earlier binding."
struct JoinTest
    field::Int   # slot index in the incoming fact
    level::Int   # level of the earlier fact that bound the variable
    lfield::Int  # slot index in that fact (0 = the fact itself)
end

"Equality test between two slots of the same fact (a variable repeated in one pattern)."
struct IntraTest
    a::Int
    b::Int
end

mutable struct AlphaMemory <: AbstractAlphaMemory
    relation::Symbol
    arity::Int
    consts::Vector{Pair{Int,Any}}
    intra::Vector{IntraTest}
    items::Vector{Fact}
    successors::Vector{Any}  # beta nodes, descendants before ancestors
end

function alpha_matches(m::AlphaMemory, f::Fact)
    v = f.values
    length(v) == m.arity || return false
    for (i, c) in m.consts
        isequal(v[i], c) || return false
    end
    for t in m.intra
        isequal(v[t.a], v[t.b]) || return false
    end
    return true
end

abstract type BetaNode end

mutable struct Token <: AbstractToken
    parent::Union{Token,Nothing}
    fact::Union{Fact,Nothing}
    node::BetaNode
    facts::Vector{Union{Fact,Nothing}}  # one entry per level; `nothing` for non-pattern levels
    children::Vector{Token}
    blockers::Vector{Fact}              # facts matching a negated pattern
    activation::Any                     # Activation or nothing
    alive::Bool
end

mutable struct RootNode <: BetaNode
    memory::Vector{Token}
    child::Union{BetaNode,Nothing}
end

mutable struct JoinNode <: BetaNode
    level::Int
    parent::BetaNode
    child::Union{BetaNode,Nothing}
    alpha::AlphaMemory
    tests::Vector{JoinTest}
    memory::Vector{Token}
end

mutable struct NegativeNode <: BetaNode
    level::Int
    parent::BetaNode
    child::Union{BetaNode,Nothing}
    alpha::AlphaMemory
    tests::Vector{JoinTest}
    memory::Vector{Token}
end

mutable struct TestNode <: BetaNode
    level::Int
    parent::BetaNode
    child::Union{BetaNode,Nothing}
    test::Any
    vars::Dict{Symbol,Tuple{Int,Int}}
    memory::Vector{Token}
end

mutable struct TerminalNode <: BetaNode
    level::Int
    parent::BetaNode
    rule::Any
    memory::Vector{Token}
end

_remove!(v::Vector, x) = (i = findfirst(y -> y === x, v); i === nothing || deleteat!(v, i); v)

function root_token(root::RootNode)
    t = Token(nothing, nothing, root, Union{Fact,Nothing}[], Token[], Fact[], nothing, true)
    push!(root.memory, t)
    return t
end

function make_token!(n::BetaNode, parent::Token, f::Union{Fact,Nothing})
    facts = Vector{Union{Fact,Nothing}}(undef, length(parent.facts) + 1)
    copyto!(facts, parent.facts)
    facts[end] = f
    t = Token(parent, f, n, facts, Token[], Fact[], nothing, true)
    push!(n.memory, t)
    push!(parent.children, t)
    f === nothing || push!(f.tokens, t)
    return t
end

function join_ok(tests::Vector{JoinTest}, t::Token, f::Fact)
    for x in tests
        isequal(f.values[x.field], _value(t.facts, x.level, x.lfield)) || return false
    end
    return true
end

# Tokens a node passes on to its child.
output_tokens(n::NegativeNode) = filter(t -> isempty(t.blockers), n.memory)
output_tokens(n::BetaNode) = copy(n.memory)

# ---- left activation: a new token arrives from the parent ----

left_activate!(env, ::Nothing, ::Token) = nothing

function left_activate!(env, n::JoinNode, t::Token)
    for f in copy(n.alpha.items)
        join_ok(n.tests, t, f) && left_activate!(env, n.child, make_token!(n, t, f))
    end
end

function left_activate!(env, n::NegativeNode, t::Token)
    nt = make_token!(n, t, nothing)
    for f in n.alpha.items
        if join_ok(n.tests, nt, f)
            push!(nt.blockers, f)
            push!(f.neg_tokens, nt)
        end
    end
    isempty(nt.blockers) && left_activate!(env, n.child, nt)
end

function left_activate!(env, n::TestNode, t::Token)
    n.test(Match(n.vars, t.facts)) && left_activate!(env, n.child, make_token!(n, t, nothing))
end

function left_activate!(env, n::TerminalNode, t::Token)
    nt = make_token!(n, t, nothing)
    rule = n.rule
    env.timetag += 1
    act = Activation(rule, nt, rule.salience, env.timetag)
    nt.activation = act
    push!(env.agenda, act)
end

# ---- right activation: a new fact arrives in an alpha memory ----

function right_activate!(env, n::JoinNode, f::Fact)
    for t in output_tokens(n.parent)
        join_ok(n.tests, t, f) && left_activate!(env, n.child, make_token!(n, t, f))
    end
end

function right_activate!(env, n::NegativeNode, f::Fact)
    for t in copy(n.memory)
        join_ok(n.tests, t, f) || continue
        if isempty(t.blockers)
            for c in copy(t.children)
                delete_token!(env, c)
            end
        end
        push!(t.blockers, f)
        push!(f.neg_tokens, t)
    end
end

# ---- removal ----

function delete_token!(env, t::Token)
    t.alive || return
    t.alive = false
    for c in copy(t.children)
        delete_token!(env, c)
    end
    empty!(t.children)
    _remove!(t.node.memory, t)
    t.parent === nothing || _remove!(t.parent.children, t)
    t.fact === nothing || _remove!(t.fact.tokens, t)
    for b in t.blockers
        _remove!(b.neg_tokens, t)
    end
    empty!(t.blockers)
    if t.activation !== nothing
        _remove!(env.agenda, t.activation)
        t.activation = nothing
    end
end

# Add a fact to every matching alpha memory of its relation, propagating as we go.
# Memories are filled one at a time so that a rule with two patterns on the same
# fact builds each combination exactly once.
function propagate_assert!(env, f::Fact)
    for m in get(env.alpha_by_relation, f.relation, AlphaMemory[])
        alpha_matches(m, f) || continue
        push!(m.items, f)
        push!(f.alpha_mems, m)
        for s in copy(m.successors)
            right_activate!(env, s, f)
        end
    end
end

function propagate_retract!(env, f::Fact)
    for m in f.alpha_mems
        _remove!(m.items, f)
    end
    empty!(f.alpha_mems)
    for t in copy(f.tokens)
        delete_token!(env, t)
    end
    for t in copy(f.neg_tokens)
        t.alive || continue
        _remove!(t.blockers, f)
        isempty(t.blockers) && left_activate!(env, t.node.child, t)
    end
    empty!(f.neg_tokens)
end

# Rules and the agenda.

"""
    Rule

A rule defined with [`defrule!`](@ref) or [`@defrule`](@ref). `r.name` is its
name, `r.salience` its priority and `r.conditions` its left-hand side.
"""
mutable struct Rule
    name::Symbol
    salience::Int
    conditions::Vector{Any}
    action::Any
    vars::Dict{Symbol,Tuple{Int,Int}}
    root::RootNode
    nodes::Vector{BetaNode}
    terminal::Union{TerminalNode,Nothing}
end

"""
    Activation

A rule instantiation waiting on the agenda: `a.rule`, its `salience`, and a
`timetag` that records when it was created. [`Match`](@ref)`(a)` gives its bindings.
"""
mutable struct Activation
    rule::Rule
    token::Token
    salience::Int
    timetag::Int
end

Match(a::Activation) = Match(a.rule.vars, a.token.facts)

"""
    matched_facts(a::Activation) -> Vector{Fact}

The facts matched by the positive patterns of an activation, in rule order.
"""
matched_facts(a::Activation) = Fact[f for f in a.token.facts if f !== nothing]

const STRATEGIES = (:depth, :breadth)

# Larger key = fires sooner.
_priority(a::Activation, strategy::Symbol) =
    (a.salience, strategy === :depth ? a.timetag : -a.timetag)

function _select(agenda::Vector{Activation}, strategy::Symbol)
    best = 1
    bestkey = _priority(agenda[1], strategy)
    for i in 2:length(agenda)
        k = _priority(agenda[i], strategy)
        if k > bestkey
            best, bestkey = i, k
        end
    end
    return best
end

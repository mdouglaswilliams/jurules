# Templates and facts.

# Forward declarations: facts keep back-references into the network.
abstract type AbstractToken end
abstract type AbstractAlphaMemory end

"""
    Template

A fact template created by [`deftemplate!`](@ref) or [`@deftemplate`](@ref): a
relation name plus an ordered list of named slots, each with a default value
(`nothing` when no default was given).
"""
struct Template
    name::Symbol
    slots::Vector{Symbol}
    defaults::Vector{Any}
    index::Dict{Symbol,Int}
    function Template(name::Symbol, slots::Vector{Symbol}, defaults::Vector{Any})
        allunique(slots) || throw(ArgumentError("template $name has duplicate slot names"))
        length(slots) == length(defaults) ||
            throw(ArgumentError("template $name: slots and defaults differ in length"))
        new(name, slots, defaults, Dict(s => i for (i, s) in enumerate(slots)))
    end
end

"""
    Fact

A fact in working memory. `f.id` is its fact index (shown as `f-<id>`),
`f.relation` its relation name and `f.values` its field values. Template facts
can be indexed by slot name (`f[:age]`); ordered facts by position (`f[1]`).
"""
mutable struct Fact
    id::Int
    relation::Symbol
    template::Union{Template,Nothing}
    values::Vector{Any}
    tokens::Vector{AbstractToken}            # beta tokens built on this fact
    neg_tokens::Vector{AbstractToken}        # negative-node tokens this fact blocks
    alpha_mems::Vector{AbstractAlphaMemory}  # alpha memories holding this fact
    live::Bool
end

Fact(id::Int, relation::Symbol, template, values::Vector{Any}) =
    Fact(id, relation, template, values, AbstractToken[], AbstractToken[], AbstractAlphaMemory[], true)

isordered(f::Fact) = f.template === nothing

Base.getindex(f::Fact, i::Integer) = f.values[i]

function Base.getindex(f::Fact, slot::Symbol)
    f.template === nothing &&
        throw(ArgumentError("ordered fact ($(f.relation) ...) has no named slots"))
    i = get(f.template.index, slot, 0)
    i == 0 && throw(ArgumentError("template $(f.relation) has no slot $slot"))
    return f.values[i]
end

_fact_key(relation::Symbol, values::Vector{Any}) = (relation, Tuple(values))

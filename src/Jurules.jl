"""
    Jurules

A CLIPS-style forward-chaining rules engine. Facts live in an
[`Environment`](@ref)'s working memory; rules are matched incrementally with a
Rete network, and activations fire in salience and strategy order.

Define things with the macros [`@deftemplate`](@ref), [`@deffacts`](@ref),
[`@defrule`](@ref) and [`@fact`](@ref), or the matching functions
[`deftemplate!`](@ref), [`deffacts!`](@ref), [`defrule!`](@ref) and
[`assert!`](@ref). Then call [`reset!`](@ref) and [`run!`](@ref).
"""
module Jurules

export Environment, Template, Fact, Rule, Activation, Match, FactSpec,
       Pattern, Not, TestCE, Var, ANY,
       deftemplate!, deffacts!, defrule!, undefrule!,
       assert!, retract!, modify!,
       reset!, clear!, run!, halt!, set_strategy!,
       facts, rules, agenda, matched_facts,
       @deftemplate, @deffacts, @defrule, @fact

include("facts.jl")
include("patterns.jl")
include("rete.jl")
include("agenda.jl")
include("rules.jl")
include("engine.jl")
include("dsl.jl")
include("show.jl")

end # module Jurules

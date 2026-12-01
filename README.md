# Jurules.jl

[![CI](https://github.com/mdouglaswilliams/jurules/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/mdouglaswilliams/jurules/actions/workflows/CI.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A forward-chaining production-rules engine for Julia, in the style of
[CLIPS](https://www.clipsrules.net/). Facts live in working memory, rules are
matched incrementally with a Rete network, and activations fire in salience
order. Rules and facts are written with a small Julia macro DSL.

Jurules follows CLIPS in spirit (templates, ordered facts, `deffacts`,
salience, refraction, conflict-resolution strategies). It isn't a drop-in
replacement: there's no CLIPS-syntax parser, and values compare with Julia's
`isequal`.

## Installation

The package isn't registered yet. Install it from GitHub:

```julia
using Pkg
Pkg.add(url = "https://github.com/mdouglaswilliams/jurules")
```

## Example

```julia
using Jurules

env = Environment()

@deftemplate env person(name, age = 0)

@deffacts env people begin
    person(name = "Ann", age = 30)
    person(name = "Bo",  age = 12)
    likes("Ann", :tea)                  # an ordered fact
end

@defrule env adult salience = 10 begin
    p = person(name = n, age = a)       # binds n, a, and the fact itself as p
    a >= 18                             # a test on bound variables
    !adult(n)                           # negation: no (adult n) fact yet
end => begin
    println("$n is an adult")
    @fact engine adult(n)               # `engine` is the running environment
end

@defrule env tea_lover begin
    adult(n)
    likes(n, :tea)
end => begin
    println("$n likes tea")
end

reset!(env)   # assert the deffacts
run!(env)     # prints "Ann is an adult", then "Ann likes tea"

facts(env)
# f-1 (person (name "Ann") (age 30))
# f-2 (person (name "Bo") (age 12))
# f-3 (likes "Ann" tea)
# f-4 (adult "Ann")
```

## Writing rules

Each line on the left-hand side of `@defrule` is one conditional element:

| Form | Meaning |
| --- | --- |
| `rel(x, :red, _)` | Ordered-fact pattern. A bare name is a variable, `_` is a wildcard, and literals are constants. |
| `rel(slot = x, other = 3)` | Template pattern. Slots you leave out match anything. |
| `f = rel(...)` | Pattern that also binds the matched fact to `f`, for use with `retract!` and `modify!`. |
| `not(rel(...))` or `!rel(...)` | Negation: no matching fact exists. |
| `a >= 18`, `x != y`, `test(iseven(a))` | Test on variables bound so far. Comparisons and operator expressions are tests automatically. Wrap a plain function call in `test(...)`, otherwise it reads as a pattern. |
| `rel($(expr))` | Compare with a value computed when the rule is defined. |

A variable that appears again later must have an equal value, which is how
patterns join. Variables first used inside `not(...)` are local to it.

Options go between the rule name and the body, e.g. `salience = 10`.

In the right-hand side, bound variables are ordinary local variables and
`engine` is the environment. Use:
- `@fact engine rel(...)` or `assert!(engine, :rel, ...)` to add facts.
- `retract!(engine, f)` to remove facts.
- `modify!(engine, f; slot = value)` to change slots.
- `halt!(engine)` to stop `run!`.

## API

The function forms take the same pieces as the macros:

```julia
deftemplate!(env, :person, :name, :age => 0)
assert!(env, :person; name = "Cy", age = 40)
assert!(env, :likes, "Cy", :coffee)
defrule!(env, :greet,
         [:p => Pattern(:person; name = Var(:n)), Not(Pattern(:greeted, Var(:n)))],
         (engine, m) -> assert!(engine, :greeted, m[:n]); salience = 5)
```

| Function | Purpose |
| --- | --- |
| `Environment(; strategy = :depth)` | A new engine instance. |
| `deftemplate!`, `@deftemplate` | Define a template with named slots and defaults. |
| `deffacts!`, `@deffacts` | Define facts that `reset!` asserts. |
| `defrule!`, `@defrule`, `undefrule!` | Define, replace or remove a rule. |
| `assert!`, `@fact`, `retract!`, `modify!` | Change working memory. Duplicate facts are ignored. `modify!` gives the fact a new index. |
| `reset!`, `run!(env; limit, trace)`, `halt!` | Run the engine. |
| `facts(env[, rel])`, `rules(env)`, `agenda(env)` | Inspect state. |
| `set_strategy!(env, :depth / :breadth)` | Conflict resolution among equal-salience activations. |
| `clear!(env)` | Remove everything. |

## Status

Milestone 1 provides core forward chaining:
- templates and ordered facts
- patterns with variables, constants and wildcards
- fact-address binding, `not` and `test`
- salience, refraction, and the depth and breadth strategies
- deffacts and reset

Not yet supported:
- `exists`, `forall`, `or` and `and` conditional elements
- multifield (`$?`) variables
- modules, deffunctions and globals
- logical (truth-maintenance) support
- other conflict strategies
- a CLIPS-syntax reader

## Development

```julia
using Pkg
Pkg.activate(".")
Pkg.test()
```

The test suite includes a randomized check of the Rete network against a
brute-force matcher.

## License

MIT. See [LICENSE](LICENSE).

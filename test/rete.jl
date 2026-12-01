# Check the incremental Rete network against a brute-force matcher.

# All complete matches of `rule` over the live facts, as vectors of fact ids
# (one per positive pattern), computed from scratch.
function brute_matches(env, rule)
    live = facts(env)
    conds = rule.conditions
    results = Vector{Int}[]

    function unify(pat, f, b)
        f.relation === pat.relation || return nothing
        if f.template === nothing
            isempty(pat.slots) && length(f.values) == length(pat.args) || return nothing
            pairs = zip(pat.args, f.values)
        else
            isempty(pat.args) || return nothing
            pairs = ((c, f[s]) for (s, c) in pat.slots)
        end
        nb = copy(b)
        for (c, v) in pairs
            if c === ANY
            elseif c isa Var
                if haskey(nb, c.name)
                    isequal(nb[c.name], v) || return nothing
                else
                    nb[c.name] = v
                end
            else
                isequal(c, v) || return nothing
            end
        end
        return nb
    end

    function rec(i, b, ids)
        if i > length(conds)
            push!(results, copy(ids))
            return
        end
        c = conds[i]
        if c isa Pattern || c isa Pair
            fv, pat = c isa Pair ? (first(c), last(c)) : (nothing, c)
            for f in live
                nb = unify(pat, f, b)
                nb === nothing && continue
                fv === nothing || (nb[fv] = f)
                push!(ids, f.id)
                rec(i + 1, nb, ids)
                pop!(ids)
            end
        elseif c isa Not
            any(f -> unify(c.pattern, f, b) !== nothing, live) || rec(i + 1, b, ids)
        elseif c isa TestCE
            c.f(b) && rec(i + 1, b, ids)   # a Dict answers m[:x] like a Match
        end
    end

    rec(1, Dict{Symbol,Any}(), Int[])
    return sort!(results)
end

rete_matches(rule) =
    sort!([Int[f.id for f in t.facts if f !== nothing] for t in rule.terminal.memory])

function check_consistent(env)
    for r in env.rules
        @test rete_matches(r) == brute_matches(env, r)
    end
    pending = [t.activation for r in env.rules for t in r.terminal.memory if t.activation !== nothing]
    @test length(pending) == length(env.agenda)
    @test all(a -> any(b -> b === a, env.agenda), pending)
end

const NOOP = (engine, m) -> nothing

function oracle_env()
    env = Environment()
    deftemplate!(env, :person, :name, :age => 1)
    x, y, z, n, a, n2 = Var(:x), Var(:y), Var(:z), Var(:n), Var(:a), Var(:n2)
    defrule!(env, :join, [Pattern(:a, x, y), Pattern(:b, y, z)], NOOP)
    defrule!(env, :intra, [Pattern(:a, x, x)], NOOP)
    defrule!(env, :neg, [Pattern(:a, x, ANY), Not(Pattern(:b, x, ANY))], NOOP)
    defrule!(env, :self, [:p => Pattern(:a, x, y), Pattern(:a, y, x)], NOOP)
    defrule!(env, :test, [Pattern(:a, x, 1), TestCE(m -> m[:x] > 1), Not(Pattern(:c, x))], NOOP)
    defrule!(env, :leadingnot, [Not(Pattern(:c, 1)), Pattern(:b, ANY, z)], NOOP)
    defrule!(env, :midnot, [Pattern(:a, x, y), Not(Pattern(:b, x, y)), Pattern(:c, x)], NOOP)
    defrule!(env, :tmpl, [Pattern(:person; name = n, age = a), Pattern(:b, a, n)], NOOP)
    defrule!(env, :tmplneg, [Pattern(:person; name = n), Not(Pattern(:person; name = n2, age = n))], NOOP)
    defrule!(env, :negnot, [Not(Pattern(:a, x, x)), Not(Pattern(:c, 2))], NOOP)
    defrule!(env, :triple, [Pattern(:c, x), Pattern(:c, y), Pattern(:c, z), TestCE(m -> m[:x] < m[:y] < m[:z])], NOOP)
    return env
end

function random_step!(rng, env)
    r = rand(rng)
    v() = rand(rng, 1:3)
    if r < 0.45
        rel = rand(rng, (:a, :b, :c, :person))
        if rel === :c
            assert!(env, :c, v())
        elseif rel === :person
            assert!(env, :person; name = v(), age = v())
        else
            assert!(env, rel, v(), v())
        end
    elseif r < 0.75
        fs = facts(env)
        isempty(fs) || retract!(env, rand(rng, fs))
    elseif r < 0.9
        ps = facts(env, :person)
        isempty(ps) || modify!(env, rand(rng, ps); age = v())
    elseif r < 0.97
        run!(env; limit = 1)
    else
        reset!(env)
    end
end

@testset "rete vs brute force" begin
    for seed in 1:20
        rng = Xoshiro(seed)
        env = oracle_env()
        check_consistent(env)
        for step in 1:150
            random_step!(rng, env)
            if step == 75
                # rules added or replaced late must see existing facts
                defrule!(env, :late, [Pattern(:b, Var(:x), Var(:x)), Not(Pattern(:a, Var(:x), 2))], NOOP)
                defrule!(env, :join, [Pattern(:b, Var(:y), Var(:z)), Pattern(:a, Var(:x), Var(:y))], NOOP)
                undefrule!(env, :intra)
            end
            check_consistent(env)
        end
    end
end

@testset "rete structure" begin
    env = Environment()
    x = Var(:x)
    r1 = defrule!(env, :r1, [Pattern(:a, x, 1)], NOOP)
    r2 = defrule!(env, :r2, [Pattern(:a, Var(:y), 1)], NOOP)
    # identical alpha tests share one alpha memory
    @test r1.nodes[1].alpha === r2.nodes[1].alpha
    @test length(env.alpha) == 1

    # a fact matching two patterns of one rule makes exactly one token
    r3 = defrule!(env, :r3, [Pattern(:a, x, ANY), Pattern(:a, ANY, x)], NOOP)
    assert!(env, :a, 1, 1)
    @test length(r3.terminal.memory) == 1

    # errors in rule definitions leave the environment unchanged
    deftemplate!(env, :t, :s)
    n = length(env.rules)
    @test_throws ArgumentError defrule!(env, :bad, [Pattern(:t; nope = 1)], NOOP)
    @test_throws ArgumentError defrule!(env, :bad, [Pattern(:t, 1)], NOOP)
    @test_throws ArgumentError defrule!(env, :bad, [Pattern(:u; s = 1)], NOOP)
    @test_throws ArgumentError defrule!(env, :bad, [:x => Pattern(:a, x, 1)], NOOP)
    @test_throws ArgumentError defrule!(env, :bad, ["nope"], NOOP)
    @test length(env.rules) == n
end

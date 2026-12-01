@testset "dsl" begin
    env = Environment()
    @deftemplate env person(name, age = 18, city)
    @test env.templates[:person].slots == [:name, :age, :city]
    @test env.templates[:person].defaults == Any[nothing, 18, nothing]
    @deftemplate env flag
    @test isempty(env.templates[:flag].slots)

    x = 5
    f = @fact env person(name = "Ann", age = x + 1)
    @test f[:age] == 6
    g = @fact env color(:red, x)
    @test g.values == Any[:red, 5]

    @deffacts env start begin
        person(name = "Bo")
        color(:blue, 1)
    end
    reset!(env)
    @test [sprint(show, f) for f in facts(env)] ==
          ["f-1 (person (name \"Bo\") (age 18) (city nil))", "f-2 (color blue 1)"]

    # constraint kinds: variable, wildcard, literal, symbol, interpolated value
    limit = 3
    seen = Any[]
    @defrule env r1 begin
        p = person(name = n, age = _, city = nothing)
        color(c, $(limit - 2))
        c == :blue
        not(person(name = "Zed"))
        test(length(n) == 2)
    end => begin
        push!(seen, (p.id, n, c))
    end
    @test run!(env) == 1
    @test seen == [(1, "Bo", :blue)]

    # salience option and `!` negation
    @defrule env r2 salience = 5 begin
        !color(:green, _)
    end => nothing
    @test env.rules[end].salience == 5
    @test env.rules[end].conditions[1] isa Not

    # classification of LHS lines
    @test Jurules._classify(:(a >= 1))[1] === :test
    @test Jurules._classify(:(a ∈ s))[1] === :test
    @test Jurules._classify(:(x && y))[1] === :test
    @test Jurules._classify(:(iseven(a)))[1] === :pattern
    @test Jurules._classify(:(test(iseven(a))))[1] === :test
    @test Jurules._classify(:(!(a > 1)))[1] === :test
    @test Jurules._classify(:(!foo(a)))[1] === :not
    @test Jurules._classify(:(f = foo(a)))[1] === :bind

    # macro-time errors
    @test_throws Exception @eval @defrule $env bad begin
        foo(a = 1, 2)
    end => nothing
    @test_throws Exception @eval @defrule $env bad begin
        foo("x$(1)")
    end => nothing
    @test_throws Exception @eval @defrule $env bad (priority = 3) begin
        foo(a)
    end => nothing
end

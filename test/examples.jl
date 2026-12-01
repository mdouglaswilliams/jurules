@testset "example: ancestors (transitive closure)" begin
    env = Environment()
    @deffacts env family begin
        parent(:alice, :bob)
        parent(:bob, :carol)
        parent(:carol, :dave)
    end
    @defrule env base begin
        parent(x, y)
    end => begin
        @fact engine ancestor(x, y)
    end
    @defrule env step begin
        ancestor(x, y)
        parent(y, z)
    end => begin
        @fact engine ancestor(x, z)
    end
    reset!(env)
    run!(env)
    pairs = Set((f[1], f[2]) for f in facts(env, :ancestor))
    @test pairs == Set([(:alice, :bob), (:bob, :carol), (:carol, :dave),
                        (:alice, :carol), (:bob, :dave), (:alice, :dave)])
end

@testset "example: classification" begin
    env = Environment()
    @deftemplate env animal(name, legs = 4, feathers = false, flies = false)
    @deftemplate env class(name, kind)
    @deffacts env zoo begin
        animal(name = "rex")
        animal(name = "tweety", legs = 2, feathers = true, flies = true)
        animal(name = "pingu", legs = 2, feathers = true)
        animal(name = "spot", legs = 6)
    end
    @defrule env bird begin
        animal(name = n, feathers = true)
    end => begin
        @fact engine class(name = n, kind = :bird)
    end
    @defrule env mammal begin
        animal(name = n, legs = 4, feathers = false)
    end => begin
        @fact engine class(name = n, kind = :mammal)
    end
    @defrule env flightless salience = -1 begin
        class(name = n, kind = :bird)
        animal(name = n, flies = false)
    end => begin
        @fact engine flightless(n)
    end
    @defrule env unknown salience = -10 begin
        animal(name = n)
        not(class(name = n))
    end => begin
        @fact engine class(name = n, kind = :unknown)
    end
    reset!(env)
    run!(env)
    kinds = Dict(f[:name] => f[:kind] for f in facts(env, :class))
    @test kinds == Dict("rex" => :mammal, "tweety" => :bird, "pingu" => :bird, "spot" => :unknown)
    @test [f[1] for f in facts(env, :flightless)] == ["pingu"]
end

@testset "example: negation re-enables a rule" begin
    env = Environment()
    log = String[]
    @defrule env idle begin
        not(task(_))
    end => begin
        push!(log, "idle")
    end
    @defrule env work begin
        t = task(name)
    end => begin
        push!(log, "work $name")
        retract!(engine, t)
    end
    reset!(env)
    @test run!(env) == 1
    @fact env task("a")
    @test run!(env) == 2
    @test log == ["idle", "work a", "idle"]
end

@testset "example: counting down with modify!" begin
    env = Environment()
    @deftemplate env counter(n)
    @defrule env tick begin
        c = counter(n = n)
        n > 0
    end => begin
        modify!(engine, c; n = n - 1)
    end
    @fact env counter(n = 5)
    @test run!(env) == 5
    @test only(facts(env))[:n] == 0
end

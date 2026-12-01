@testset "agenda" begin
    function fired_order(strategy)
        env = Environment(; strategy)
        order = Symbol[]
        log(name) = (engine, m) -> push!(order, Symbol(name, "_", m[:x]))
        defrule!(env, :low, [Pattern(:go, Var(:x))], log(:low); salience = -5)
        defrule!(env, :mid, [Pattern(:go, Var(:x))], log(:mid))
        defrule!(env, :high, [Pattern(:go, Var(:x))], log(:high); salience = 10)
        assert!(env, :go, 1)
        assert!(env, :go, 2)
        run!(env)
        return order
    end

    # salience first; then newest (depth) or oldest (breadth) first
    @test fired_order(:depth) == [:high_2, :high_1, :mid_2, :mid_1, :low_2, :low_1]
    @test fired_order(:breadth) == [:high_1, :high_2, :mid_1, :mid_2, :low_1, :low_2]

    env = Environment()
    @test_throws ArgumentError set_strategy!(env, :random)
    @test_throws ArgumentError Environment(; strategy = :lex)
    set_strategy!(env, :breadth)
    @test env.strategy === :breadth

    # agenda() lists activations in firing order and prints CLIPS-style
    defrule!(env, :r, [Pattern(:n, Var(:x)), Not(Pattern(:stop))], (e, m) -> nothing; salience = 3)
    f1 = assert!(env, :n, 1)
    f2 = assert!(env, :n, 2)
    acts = agenda(env)
    @test [matched_facts(a) for a in acts] == [[f1], [f2]]
    @test sprint(show, acts[1]) == "3 r: f-1,*"
    @test Match(acts[1])[:x] == 1

    # a blocking fact withdraws activations; retracting it restores them
    s = assert!(env, :stop)
    @test isempty(agenda(env))
    retract!(env, s)
    @test length(agenda(env)) == 2

    # limit and halt!
    @test run!(env; limit = 1) == 1
    @test length(agenda(env)) == 1
    env2 = Environment()
    defrule!(env2, :h, [Pattern(:n, Var(:x))], (e, m) -> halt!(e))
    assert!(env2, :n, 1); assert!(env2, :n, 2)
    @test run!(env2) == 1
    @test run!(env2) == 1
    @test run!(env2) == 0
end

@testset "refraction" begin
    env = Environment()
    deftemplate!(env, :counter, :n => 0)
    count = Ref(0)
    defrule!(env, :touch, [Pattern(:counter; n = Var(:n))], (e, m) -> (count[] += 1))
    c = assert!(env, :counter)
    @test run!(env) == 1
    @test run!(env) == 0   # same match doesn't fire twice
    @test count[] == 1
    modify!(env, c; n = 1) # modify! creates a new fact, so a new match
    @test run!(env) == 1
    @test count[] == 2
end

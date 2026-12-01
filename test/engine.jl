@testset "engine" begin
    env = Environment()
    @deftemplate env item(name, qty = 0)
    @deffacts env stock begin
        item(name = "apple", qty = 3)
        item(name = "pear")
    end
    @deffacts env extra begin
        restock("pear")
    end

    # a rule with no patterns activates at definition and again after reset!
    boots = Ref(0)
    @defrule env boot begin end => begin
        boots[] += 1
    end
    @test length(agenda(env)) == 1

    @defrule env restock_item begin
        restock(n)
        i = item(name = n, qty = q)
        q < 5
    end => begin
        modify!(engine, i; qty = q + 5)
    end

    reset!(env)
    @test [f.id for f in facts(env)] == [1, 2, 3]
    @test run!(env) == 2
    @test boots[] == 1
    @test [f[:qty] for f in facts(env, :item)] == [3, 5]

    # reset! starts over: facts renumbered and the boot rule re-armed
    reset!(env)
    @test [f.id for f in facts(env)] == [1, 2, 3]
    @test run!(env) == 2
    @test boots[] == 2

    # redefining a deffacts group replaces it
    deffacts!(env, :extra, FactSpec[])
    reset!(env)
    @test length(facts(env)) == 2

    # redefining a rule replaces it; undefrule! removes it
    @test length(rules(env)) == 2
    defrule!(env, :boot, [Pattern(:never)], (e, m) -> nothing)
    @test length(rules(env)) == 2
    @test isempty(agenda(env))
    @test undefrule!(env, :boot)
    @test !undefrule!(env, :boot)
    @test [r.name for r in rules(env)] == [:restock_item]

    # retract! inside an action withdraws other activations using that fact
    env2 = Environment()
    fired = Symbol[]
    defrule!(env2, :consume, [:f => Pattern(:token, Var(:x))],
             (e, m) -> (push!(fired, :consume); retract!(e, m[:f])); salience = 1)
    defrule!(env2, :observe, [Pattern(:token, Var(:x))], (e, m) -> push!(fired, :observe))
    assert!(env2, :token, 1)
    @test run!(env2) == 1
    @test fired == [:consume]

    # clear! removes everything
    clear!(env)
    @test isempty(env.templates) && isempty(rules(env)) && isempty(facts(env)) &&
          isempty(env.deffacts) && isempty(agenda(env))
    @test sprint(show, env) ==
          "Environment(0 templates, 0 rules, 0 facts, 0 activations, strategy = :depth)"
end

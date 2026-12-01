@testset "facts" begin
    env = Environment()
    t = deftemplate!(env, :person, :name, :age => 0)
    @test t.slots == [:name, :age]
    @test sprint(show, t) == "(deftemplate person (slot name) (slot age (default 0)))"

    f = assert!(env, :person; name = "Ann")
    @test f.id == 1
    @test f[:name] == "Ann"
    @test f[:age] == 0
    @test sprint(show, f) == "f-1 (person (name \"Ann\") (age 0))"

    g = assert!(env, :likes, "Ann", :tea)
    @test g[1] == "Ann" && g[2] === :tea
    @test sprint(show, g) == "f-2 (likes \"Ann\" tea)"

    # duplicates are ignored
    @test assert!(env, :likes, "Ann", :tea) === nothing
    @test assert!(env, :person; name = "Ann", age = 0) === nothing
    @test length(facts(env)) == 2
    @test facts(env, :likes) == [g]

    # argument errors
    @test_throws ArgumentError assert!(env, :person, "Ann")
    @test_throws ArgumentError assert!(env, :person; nope = 1)
    @test_throws ArgumentError assert!(env, :thing; x = 1)
    @test_throws ArgumentError g[:x]
    @test_throws ArgumentError f[:nope]

    # modify! retracts and asserts with a new id
    h = modify!(env, f; age = 31)
    @test !f.live && h.live
    @test h.id == 3 && h[:age] == 31
    @test_throws ArgumentError modify!(env, f; age = 1)
    @test_throws ArgumentError modify!(env, g)

    @test retract!(env, g)
    @test !retract!(env, g)
    @test retract!(env, 3)
    @test !retract!(env, 99)
    @test isempty(facts(env))

    # templates can't be redefined while in use
    assert!(env, :person; name = "Bo")
    @test_throws ArgumentError deftemplate!(env, :person, :name)
    @test_throws ArgumentError deftemplate!(env, :dup, :a, :a)
end

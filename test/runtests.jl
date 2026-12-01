using Jurules
using Test
using Random

@testset "Jurules.jl" begin
    include("facts.jl")
    include("dsl.jl")
    include("rete.jl")
    include("agenda.jl")
    include("engine.jl")
    include("examples.jl")
end

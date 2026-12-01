using Jurules
using Test

@testset "Jurules.jl" begin
    @test greet() == "Hello, world!"
    @test greet("Julia") == "Hello, Julia!"
end

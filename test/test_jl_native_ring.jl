using Test
include(joinpath(@__DIR__, "..", "research", "modelify", "jl_native_model", "native_ring.jl"))

@testset "JL native circular ring block" begin
    N = JLNativeRing.N
    x = reshape(Float32[mod(i, 9)-4 for i in 0:N-1], N, 1)
    identity_kernel = zeros(Float32, 1, N); identity_kernel[1,1] = 1f0
    @test vec(JLNativeRing.ring_forward(x, identity_kernel; relu=false)) == vec(x)

    rotate_kernel = zeros(Float32, 1, N); rotate_kernel[1,2] = 1f0
    rotated = vec(JLNativeRing.ring_forward(x, rotate_kernel; relu=false))
    @test rotated == [x[mod(k-1,N)+1,1] for k in 0:N-1]

    gc = JLNativeRing.gradcheck()
    @test gc.relative_error < 1f-3

    model, result = JLNativeRing.train_xor(steps=250)
    @test result.parameters == 770
    @test result.after.loss < result.before.loss
    @test result.after.accuracy >= 0.95
end

module JLNativeRing

using Random, Serialization, LinearAlgebra

export RingModel, ring_forward, ring_backward, train_xor, evaluate, run_experiment, SequenceModel, train_copy_task

const N = 64

mutable struct SequenceModel
    embedding::Matrix{Float32}  # vocab × 64, as in the NHIT language-model input path
    taps::Matrix{Float32}       # groups × 64 circular kernels
    readout::Matrix{Float32}    # vocab × (groups*64)
    bias::Vector{Float32}
    m_embedding::Matrix{Float32}; v_embedding::Matrix{Float32}
    m_taps::Matrix{Float32}; v_taps::Matrix{Float32}
    m_readout::Matrix{Float32}; v_readout::Matrix{Float32}
    m_bias::Vector{Float32}; v_bias::Vector{Float32}
    step::Int
end

function SequenceModel(seed=20261016; vocab=8,groups=4)
    rng=MersenneTwister(seed); e=randn(rng,Float32,vocab,N).*0.05f0; t=randn(rng,Float32,groups,N).*0.08f0
    w=randn(rng,Float32,vocab,groups*N).*sqrt(2f0/(groups*N)); b=zeros(Float32,vocab)
    SequenceModel(e,t,w,b,zeros(size(e)),zeros(size(e)),zeros(size(t)),zeros(size(t)),zeros(size(w)),zeros(size(w)),zeros(size(b)),zeros(size(b)),0)
end

sequence_parameter_count(m::SequenceModel)=length(m.embedding)+length(m.taps)+length(m.readout)+length(m.bias)

function positional_ring(m::SequenceModel, tokens::AbstractMatrix{<:Integer})
    x=zeros(Float32,N,size(tokens,2))
    @inbounds for p in axes(tokens,1), b in axes(tokens,2), k in 0:N-1
        x[k+1,b] += m.embedding[tokens[p,b],mod(k-p+1,N)+1]
    end
    x ./ Float32(size(tokens,1))
end

function sequence_logits(m::SequenceModel,tokens)
    x=positional_ring(m,tokens); pre=ring_forward(x,m.taps;relu=false); h=max.(pre,0f0); flat=reshape(h,size(m.taps,1)*N,size(tokens,2))
    m.readout*flat .+ m.bias, x, pre, h, flat
end

function sequence_batch_update!(m,tokens,targets;lr=0.003f0)
    z,x,pre,h,flat=sequence_logits(m,tokens); bsz=size(tokens,2); dz=similar(z); loss=0.0; correct=0
    for b in 1:bsz
        v=@view z[:,b]; mx=maximum(v); p=exp.(v.-mx); den=sum(p); loss += mx+log(den)-v[targets[b]]; dz[:,b].=p./den; dz[targets[b],b]-=1f0; correct += argmax(v)==targets[b]
    end
    dz ./= bsz; dw=dz*flat'; db=vec(sum(dz,dims=2)); dh=reshape(m.readout'*dz,size(h)); dx,dt=ring_backward(x,m.taps,pre,dh)
    de=zeros(Float32,size(m.embedding))
    @inbounds for pos in axes(tokens,1), b in axes(tokens,2), k in 0:N-1
        de[tokens[pos,b],mod(k-pos+1,N)+1] += dx[k+1,b] / Float32(size(tokens,1))
    end
    m.step+=1
    for (p,g,mm,vv) in ((m.embedding,de,m.m_embedding,m.v_embedding),(m.taps,dt,m.m_taps,m.v_taps),(m.readout,dw,m.m_readout,m.v_readout),(m.bias,db,m.m_bias,m.v_bias))
        mm .= 0.9f0.*mm .+ 0.1f0.*g; vv .= 0.999f0.*vv .+ 0.001f0.*g.^2
        p .-= lr.*(mm./(1-0.9f0^m.step))./(sqrt.(vv./(1-0.999f0^m.step)).+1f-8)
    end
    return loss/bsz,correct/bsz
end

function sequence_evaluate(m,tokens,targets)
    z,_,_,_,_=sequence_logits(m,tokens); loss=0.0; correct=0
    for b in eachindex(targets)
        v=@view z[:,b]; mx=maximum(v); loss += mx+log(sum(exp.(v.-mx)))-v[targets[b]]; correct+=argmax(v)==targets[b]
    end
    (loss=loss/length(targets),accuracy=correct/length(targets))
end

function copy_data(seed,n;vocab=8,context=8)
    rng=MersenneTwister(seed); tokens=rand(rng,1:vocab,context,n); targets=vec(tokens[1,:]); tokens,targets
end

function train_copy_task(;seed=20261016,steps=500,batch=32,vocab=8,context=8,groups=4)
    tr,ty=copy_data(seed,2048;vocab=vocab,context=context); te,ey=copy_data(seed+1,512;vocab=vocab,context=context); m=SequenceModel(seed;vocab=vocab,groups=groups); before=sequence_evaluate(m,te,ey); rng=MersenneTwister(seed+2)
    for step in 1:steps
        ids=rand(rng,1:size(tr,2),batch); l,a=sequence_batch_update!(m,tr[:,ids],ty[ids])
        step%max(1,steps÷5)==0 && println("SEQ step=$step train_loss=$(round(l,digits=4)) train_acc=$(round(a,digits=4)) test_acc=$(round(sequence_evaluate(m,te,ey).accuracy,digits=4))")
    end
    after=sequence_evaluate(m,te,ey); (model=m,metrics=(before=before,after=after,steps=steps,train_examples=size(tr,2),test_examples=size(te,2),context=context,parameters=sequence_parameter_count(m)))
end

mutable struct RingModel
    taps::Matrix{Float32}       # groups × 64, one native Z/64 kernel per group
    readout::Matrix{Float32}    # classes × (groups*64)
    bias::Vector{Float32}
    mtaps::Matrix{Float32}
    vtaps::Matrix{Float32}
    mreadout::Matrix{Float32}
    vreadout::Matrix{Float32}
    mbias::Vector{Float32}
    vbias::Vector{Float32}
    step::Int
end

function RingModel(seed::Integer=20261016; groups::Integer=4, classes::Integer=2)
    rng = MersenneTwister(seed)
    taps = randn(rng, Float32, groups, N) .* 0.08f0
    readout = randn(rng, Float32, classes, groups*N) .* sqrt(2f0/(groups*N))
    bias = zeros(Float32, classes)
    return RingModel(taps, readout, bias, zeros(size(taps)), zeros(size(taps)),
        zeros(size(readout)), zeros(size(readout)), zeros(size(bias)), zeros(size(bias)), 0)
end

parameter_count(m::RingModel) = length(m.taps) + length(m.readout) + length(m.bias)

"""NHIT forward core: circular convolution on Z/64 with optional inter-ring ReLU."""
function ring_forward(x::AbstractMatrix{<:Real}, taps::AbstractMatrix{<:Real}; relu=true)
    size(x,1) == N || throw(DimensionMismatch("NHIT input must have 64 positions"))
    h = Array{Float32}(undef, size(taps,1), N, size(x,2))
    @inbounds for g in axes(taps,1), b in axes(x,2), k in 0:N-1
        acc = 0f0
        for j in 0:N-1
            acc += Float32(x[j+1,b]) * Float32(taps[g, mod(k-j,N)+1])
        end
        h[g,k+1,b] = relu ? max(acc, 0f0) : acc
    end
    return h
end

"""Exact reverse derivative of the unquantized ring operation and optional ReLU."""
function ring_backward(x::AbstractMatrix{<:Real}, taps::AbstractMatrix{<:Real}, preact::Array{Float32,3}, grad_h::Array{Float32,3}; relu=true)
    size(preact) == size(grad_h) || throw(DimensionMismatch("activation gradient shape mismatch"))
    dx = zeros(Float32, size(x)); dtaps = zeros(Float32, size(taps))
    @inbounds for g in axes(taps,1), b in axes(x,2), k in 0:N-1
        d = grad_h[g,k+1,b] * (!relu || preact[g,k+1,b] > 0f0 ? 1f0 : 0f0)
        for j in 0:N-1
            t = mod(k-j,N)+1
            dx[j+1,b] += d * taps[g,t]
            dtaps[g,t] += d * Float32(x[j+1,b])
        end
    end
    return dx, dtaps
end

function logits(m::RingModel, x)
    pre = ring_forward(x, m.taps; relu=false)
    h = max.(pre, 0f0)
    flat = reshape(h, size(m.taps,1)*N, size(x,2))
    return m.readout * flat .+ m.bias, pre, h, flat
end

function batch_gradient!(m, x, y; lr=0.003f0)
    z, pre, h, flat = logits(m,x); bsz=size(x,2); dz=similar(z); loss=0.0; correct=0
    @inbounds for b in 1:bsz
        mx=maximum(@view z[:,b]); den=mx+log(sum(exp.(Float64.(@view(z[:,b]) .- mx))))
        loss += den - z[y[b],b]
        p=exp.(z[:,b] .- mx); p ./= sum(p); dz[:,b] .= p; dz[y[b],b] -= 1f0
        correct += argmax(@view(z[:,b])) == y[b]
    end
    dz ./= bsz
    dw = dz * flat'; db = vec(sum(dz,dims=2)); dh = reshape(m.readout' * dz, size(h)); _, dt = ring_backward(x,m.taps,pre,dh)
    m.step += 1; beta1=0.9f0; beta2=0.999f0; eps=1f-8
    for (p,g,mm,vv) in ((m.taps,dt,m.mtaps,m.vtaps),(m.readout,dw,m.mreadout,m.vreadout),(m.bias,db,m.mbias,m.vbias))
        mm .= beta1 .* mm .+ (1-beta1) .* g; vv .= beta2 .* vv .+ (1-beta2) .* g.^2
        mh=mm ./ (1-beta1^m.step); vh=vv ./ (1-beta2^m.step)
        p .-= lr .* mh ./ (sqrt.(vh) .+ eps)
    end
    return loss/bsz, correct/bsz
end

function make_data(seed, n)
    rng=MersenneTwister(seed); x=zeros(Float32,N,n); y=Vector{Int}(undef,n)
    # Two sparse symbols occupy fixed ring positions; target is their XOR.
    # This tests whether trainable ring filters can bind two positions through
    # a nonlinear representation and a learned readout.
    for b in 1:n
        a=rand(rng,0:1); c=rand(rng,0:1)
        x[7,b]=a==1 ? 1f0 : -1f0; x[23,b]=c==1 ? 1f0 : -1f0
        y[b]=(xor(a==1,c==1) ? 2 : 1)
    end
    return x,y
end

function evaluate(m, x, y)
    z,_,_,_=logits(m,x); loss=0.0; correct=0
    for b in eachindex(y)
        mx=maximum(@view z[:,b]); loss += mx + log(sum(exp.(Float64.(@view(z[:,b]) .- mx)))) - z[y[b],b]
        correct += argmax(@view(z[:,b])) == y[b]
    end
    return (loss=loss/length(y), accuracy=correct/length(y))
end

function quantize_taps_int4(taps)
    q=Matrix{Int8}(undef,size(taps)); scales=Vector{Float32}(undef,size(taps,1))
    for g in axes(taps,1)
        scales[g]=max(maximum(abs.(@view taps[g,:]))/7f0,1f-8)
        q[g,:].=Int8.(clamp.(round.(Int, taps[g,:]./scales[g]),-8,7))
    end
    q,scales
end

"""NHIT-style integer ring inference: INT8 input, INT4 taps, INT32 MAC, shift, sat8, ReLU."""
function integer_features(x,taps;shift=3)
    qt,_=quantize_taps_int4(taps); xin=Int8.(clamp.(round.(x.*64f0),-128,127)); out=zeros(Int8,size(taps,1),N,size(x,2))
    @inbounds for g in axes(taps,1), b in axes(x,2), k in 0:N-1
        acc=Int32(0)
        for j in 0:N-1; acc += Int32(xin[j+1,b])*Int32(qt[g,mod(k-j,N)+1]); end
        v=clamp(acc >> shift,-128,127); out[g,k+1,b]=Int8(max(v,0))
    end
    return out
end

function evaluate_integer(m,x,y;shift=3)
    h=Float32.(integer_features(x,m.taps;shift=shift)); flat=reshape(h,size(m.taps,1)*N,size(x,2)); z=m.readout*flat .+ m.bias
    correct=sum(argmax(@view(z[:,b]))==y[b] for b in eachindex(y)); return (accuracy=correct/length(y),)
end

"""Integer-only sequence path modeled on jl_lm.c; reports approximate INT8/INT4 inference, not NHIT bundle compatibility."""
function sequence_integer_logits(m::SequenceModel,tokens;ring_shift=3)
    escale=max(maximum(abs,m.embedding)/127f0,1f-8)
    e=Int8.(clamp.(round.(Int,m.embedding./escale),-128,127))
    x=zeros(Int8,N,size(tokens,2))
    @inbounds for b in axes(tokens,2), k in 0:N-1
        acc=Int32(0)
        for p in axes(tokens,1)
            acc += Int32(e[tokens[p,b],mod(k-p+1,N)+1])
        end
        x[k+1,b]=Int8(clamp(acc÷Int32(size(tokens,1)),-128,127))
    end
    qt,_=quantize_taps_int4(m.taps); h=zeros(Int8,size(m.taps,1),N,size(tokens,2))
    @inbounds for g in axes(m.taps,1), b in axes(tokens,2), k in 0:N-1
        acc=Int32(0)
        for j in 0:N-1; acc += Int32(x[j+1,b])*Int32(qt[g,mod(k-j,N)+1]); end
        h[g,k+1,b]=Int8(max(clamp(acc >> ring_shift,-128,127),0))
    end
    # A single global scale preserves class-to-class logit comparability.
    wscale=max(maximum(abs,m.readout)/127f0,1f-8)
    w=Int8.(clamp.(round.(Int,m.readout./wscale),-128,127))
    logits=zeros(Int32,size(m.readout,1),size(tokens,2))
    @inbounds for b in axes(tokens,2), row in axes(m.readout,1)
        acc=Int32(0)
        for c in 1:size(w,2); acc += Int32(w[row,c])*Int32(h[div(c-1,N)+1,mod(c-1,N)+1,b]); end
        logits[row,b]=acc
    end
    logits
end

function evaluate_sequence_integer(m,tokens,targets;ring_shift=3)
    z=sequence_integer_logits(m,tokens;ring_shift=ring_shift)
    (accuracy=sum(argmax(@view(z[:,b]))==targets[b] for b in eachindex(targets))/length(targets),)
end

function gradcheck(seed=77)
    x,y=make_data(seed,3); m=RingModel(seed;groups=2); z,pre,h,flat=logits(m,x); dz=zeros(Float32,size(z)); b=1; dz[:,b].=exp.(z[:,b])./sum(exp.(z[:,b])); dz[y[b],b]-=1f0
    dh=reshape(m.readout' * dz,size(h)); _,dt=ring_backward(x,m.taps,pre,dh)
    gi=CartesianIndex(1,mod(7-1,N)+1); analytic=dt[gi]; old=m.taps[gi]; eps=1f-3
    objective()=evaluate(m,x[:,1:1],y[1:1]).loss
    m.taps[gi]=old+eps; plus=objective(); m.taps[gi]=old-eps; minus=objective(); m.taps[gi]=old
    numerical=Float32((plus-minus)/(2eps)); rel=abs(analytic-numerical)/max(abs(analytic)+abs(numerical),1f-6)
    return (analytic=analytic,numerical=numerical,relative_error=rel)
end

function train_xor(;seed=20261016, steps=600, batch=32, groups=4, lr=0.003f0)
    train_x,train_y=make_data(seed,512); test_x,test_y=make_data(seed+1,512); model=RingModel(seed;groups=groups); before=evaluate(model,test_x,test_y); rng=MersenneTwister(seed+2)
    for step in 1:steps
        ids=rand(rng,1:size(train_x,2),batch); l,a=batch_gradient!(model,train_x[:,ids],train_y[ids];lr=lr)
        step % max(1,steps÷6)==0 && println("step=$step train_loss=$(round(l,digits=4)) train_acc=$(round(a,digits=4)) test_acc=$(round(evaluate(model,test_x,test_y).accuracy,digits=4))")
    end
    after=evaluate(model,test_x,test_y)
    return model,(before=before,after=after,steps=steps,training_examples=size(train_x,2),test_examples=size(test_x,2),parameters=parameter_count(model))
end

function run_experiment(;out="research/modelify/jl_native_model/artifacts/xor.chk")
    gc=gradcheck(); println("GRADCHECK ",gc); gc.relative_error < 0.01 || error("analytic ring gradient failed finite-difference check")
    model,metrics=train_xor(); mkpath(dirname(out)); open(out,"w") do io; serialize(io,(schema="jl-native-ring/v1",model=model,metrics=metrics,seed=20261016)); end
    loaded=open(deserialize,out); x,y=make_data(20261017,512); println("CHECKPOINT_RELOAD parameters=$(parameter_count(loaded.model)) float_test_accuracy=$(loaded.metrics.after.accuracy) path=$(abspath(out))")
    for shift in 0:8; println("INTEGER_INFERENCE shift=$shift accuracy=$(evaluate_integer(loaded.model,x,y;shift=shift).accuracy)"); end
    seq=train_copy_task(steps=500); seqpath=joinpath(dirname(out),"sequence-copy.chk"); open(seqpath,"w") do io; serialize(io,(schema="jl-native-sequence/v1",model=seq.model,metrics=seq.metrics,seed=20261016)); end
    reloaded=open(deserialize,seqpath); _,ey=copy_data(20261017,512); ex,_=copy_data(20261017,512); println("SEQUENCE_CHECKPOINT_RELOAD parameters=$(sequence_parameter_count(reloaded.model)) float_test_accuracy=$(reloaded.metrics.after.accuracy) integer_test_accuracy=$(evaluate_sequence_integer(reloaded.model,ex,ey).accuracy) path=$(abspath(seqpath))")
    return metrics
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    using .JLNativeRing
    JLNativeRing.run_experiment()
end

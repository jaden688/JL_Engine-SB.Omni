using Random
using Statistics
using Serialization
using JSON
using Printf

mutable struct TransitionModel
    w1::Matrix{Float32}; b1::Vector{Float32}; w2::Matrix{Float32}; b2::Vector{Float32}
end

function TransitionModel(seed=20261016; hidden=64)
    r=MersenneTwister(seed); TransitionModel(randn(r,Float32,hidden,8).*0.15f0,zeros(Float32,hidden),randn(r,Float32,32,hidden).*0.15f0,zeros(Float32,32))
end

function load_transitions(path)
    xs=Vector{Vector{Float32}}(); ys=Int[]; yr=Int[]
    for line in eachline(path)
        row=JSON.parse(line); inp=row["input"]; x=Float32(inp["x"]); y=Float32(inp["y"])
        for t in row["transitions"]
            push!(xs,Float32[t["op"]/7,t["a"]/16,t["b"]/16,t["r_before"]/64,t["state_before"]/16,y/16,x/16,1f0])
            push!(ys,Int(t["state_after"])+1); push!(yr,1+mod(Int(t["r_after"]),16))
        end
    end
    n=length(ys); (x=hcat(xs...), ys=ys, yr=yr)
end

function lossgrad!(m,d,ids,lr)
    n=length(ids); h=m.w1*d.x[:,ids] .+ m.b1; q=max.(h,0f0); z=m.w2*q .+ m.b2; dz=zeros(Float32,32,n); loss=0.0; ok=0; rok=0
    for j in 1:n
        for (lo,hi,label) in ((1,16,d.ys[ids[j]]),(17,32,16+d.yr[ids[j]]))
            v=@view z[lo:hi,j]; mx=maximum(v); p=exp.(v.-mx); p./=sum(p); loss += mx+log(sum(exp.(v.-mx)))-v[label-lo+1]; dz[lo:hi,j].=p; dz[label,j]-=1f0
            ok += argmax(@view z[lo:hi,j]) == label-lo+1
            rok += lo == 17 && argmax(@view z[lo:hi,j]) == d.yr[ids[j]]
        end
    end
    dz ./= n; dw2=dz*q'; db2=vec(sum(dz,dims=2)); dq=m.w2'*dz; dh=dq.*(h .> 0f0); dw1=dh*d.x[:,ids]'; db1=vec(sum(dh,dims=2)); m.w2 .-= lr.*dw2; m.b2 .-= lr.*db2; m.w1 .-= lr.*dw1; m.b1 .-= lr.*db1
    loss/(2n), ok/(2n), rok/n
end

function evaluate(m,d)
    h=m.w1*d.x .+ m.b1; z=m.w2*max.(h,0f0) .+ m.b2; s=0; r=0; loss=0.0
    for j in axes(z,2)
        for (lo,hi,label) in ((1,16,d.ys[j]),(17,32,16+d.yr[j]))
            v=@view z[lo:hi,j]; mx=maximum(v); loss += mx+log(sum(exp.(v.-mx)))-v[label-lo+1]; lo == 1 ? (s += argmax(v)==d.ys[j]) : (r += argmax(v)==d.yr[j])
        end
    end
    (loss=loss/(2size(z,2)),state_accuracy=s/size(z,2),register_accuracy=r/size(z,2))
end

root=length(ARGS)>=1 ? ARGS[1] : "research/modelify/artifacts/teacher"; out=length(ARGS)>=2 ? ARGS[2] : "research/modelify/artifacts/transition.chk"; seed=20261016
train=load_transitions(joinpath(root,"train.jsonl")); valid=load_transitions(joinpath(root,"valid.jsonl")); test=load_transitions(joinpath(root,"test.jsonl")); m=TransitionModel(seed); before=evaluate(m,test); rng=MersenneTwister(seed); started=time()
for epoch in 1:300
    ids=collect(1:size(train.x,2)); shuffle!(rng,ids); lossgrad!(m,train,ids,0.08f0)
end
after=evaluate(m,test); valid_after=evaluate(m,valid); serialize(out,m); println(@sprintf("TRANSITION before_loss=%.5f after_loss=%.5f state_before=%.4f state_after=%.4f register_after=%.4f valid_state=%.4f valid_register=%.4f seconds=%.3f transitions=%d",before.loss,after.loss,before.state_accuracy,after.state_accuracy,after.register_accuracy,valid_after.state_accuracy,valid_after.register_accuracy,time()-started,size(train.x,2)))

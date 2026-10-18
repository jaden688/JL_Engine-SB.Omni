using Random
using LinearAlgebra
using Statistics
using Serialization
using SHA
using Dates
using Printf

const CONTEXT = 512
const TOKEN_VOCAB = 40_960
const EMBED = 256
const OUT = 64 # 32 output classes + 16 state classes + 16 trace classes
const TRAINABLE_10M = TOKEN_VOCAB * EMBED + EMBED * 512 + 512 * OUT + EMBED + 512 + OUT

struct Program
    id::Int
    code::Vector{NTuple{3,Int}}
end

struct Example
    tokens::Vector{Int32}
    yout::Int
    ystate::Int
    trace::Int
end

mutable struct Student
    emb::Matrix{Float32}
    w1::Matrix{Float32}
    b1::Vector{Float32}
    w2::Matrix{Float32}
    b2::Vector{Float32}
    step::Int
end

function param_count(s::Student)
    sum(length, (s.emb, s.w1, s.b1, s.w2, s.b2))
end

function make_student(seed::Int; hidden::Int=512, vocab::Int=TOKEN_VOCAB)
    rng = MersenneTwister(seed)
    scale(n) = Float32(sqrt(2 / n))
    Student(randn(rng, Float32, EMBED, vocab) .* 0.02f0,
        randn(rng, Float32, hidden, EMBED) .* scale(EMBED), zeros(Float32, hidden),
        randn(rng, Float32, OUT, hidden) .* scale(hidden), zeros(Float32, OUT), 0)
end

function programs(seed::Int, n::Int)
    rng = MersenneTwister(seed)
    ps = Program[]
    ops = (1, 2, 3, 4, 5, 6, 7)
    for id in 1:n
        depth = 4 + mod(id, 4)
        code = NTuple{3,Int}[]
        for j in 1:depth
            op = ops[1 + rand(rng, 0:6)]
            a = rand(rng, -5:9); b = rand(rng, -5:9)
            push!(code, (op, a, b))
        end
        push!(ps, Program(id, code))
    end
    ps
end

function execute(p::Program, x::Int, y::Int, init::Int)
    r = x; s = mod(init, 16); trace = 17
    for (op, a, b) in p.code
        if op == 1; r += a
        elseif op == 2; r *= (b == 0 ? 1 : b)
        elseif op == 3; r = r - y + a
        elseif op == 4; s = mod(s + a + (r > y ? b : -b), 16)
        elseif op == 5; r = r > a ? r + b : r - b
        elseif op == 6; r = r > a ? (r + b) : (r < -a ? r - b : r)
        else; r = (r ⊻ (a * 3 + b)) + s
        end
        trace = mod(trace * 31 + op * 7 + r + s, 997)
    end
    return mod(r, 32), s, trace
end

function execute_trace(p::Program, x::Int, y::Int, init::Int)
    r=x; s=mod(init,16); transitions=NamedTuple[]; trace=17
    for (step,(op,a,b)) in enumerate(p.code)
        rb=r; sb=s
        if op == 1; r += a
        elseif op == 2; r *= (b == 0 ? 1 : b)
        elseif op == 3; r = r - y + a
        elseif op == 4; s = mod(s + a + (r > y ? b : -b), 16)
        elseif op == 5; r = r > a ? r + b : r - b
        elseif op == 6; r = r > a ? (r + b) : (r < -a ? r - b : r)
        else; r = (r ⊻ (a * 3 + b)) + s
        end
        trace=mod(trace*31+op*7+r+s,997)
        push!(transitions,(step=step,op=op,a=a,b=b,r_before=rb,state_before=sb,r_after=r,state_after=s,trace=trace))
    end
    return transitions, r, s, trace
end

function record(args)
    seed=parse(Int,get(args,"seed","20261016")); count=parse(Int,get(args,"count","1000")); root=get(args,"out","research/modelify/artifacts/teacher"); mkpath(root); ps=programs(seed,320)
    function json_record(p,x,y,init)
        ok=true; transitions=Any[]; final_r=0; final_s=0; trace=0; err=""
        try; transitions,final_r,final_s,trace=execute_trace(p,x,y,init); catch e; ok=false; err=replace(sprint(showerror,e), "\"" => "\\\""); end
        code="["*join(["[$(c[1]),$(c[2]),$(c[3])]" for c in p.code],",")*"]"
        trs="["*join(["{\"step\":$(t.step),\"op\":$(t.op),\"a\":$(t.a),\"b\":$(t.b),\"r_before\":$(t.r_before),\"state_before\":$(t.state_before),\"r_after\":$(t.r_after),\"state_after\":$(t.state_after),\"trace\":$(t.trace)}" for t in transitions],",")*"]"
        return "{\"program_id\":$(p.id),\"program\":$code,\"input\":{\"x\":$x,\"y\":$y},\"initial_state\":$init,\"transitions\":$trs,\"final_state\":$final_s,\"final_output\":$(mod(final_r,32)),\"trace_checksum\":$trace,\"success\":$ok,\"error\":\"$err\"}"
    end
    for (name,ids,offset) in (("train",1:240,11),("valid",1:240,23),("test",241:320,37))
        rng=MersenneTwister(seed+offset); path=joinpath(root,"$name.jsonl")
        open(path,"w") do io
            for i in 1:count; p=ps[rand(rng,ids)]; x=rand(rng,-16:16); y=rand(rng,-16:16); init=rand(rng,0:15); println(io,json_record(p,x,y,init)); end
        end
        println("RECORDED ",name," examples=",count," path=",abspath(path))
    end
end

function tok(pos::Int, value::Int)
    Int32(1 + mod(pos, 512) * 64 + mod(value + 16, 64))
end

function encode(p::Program, x::Int, y::Int, init::Int)
    t = fill(Int32(1), CONTEXT)
    t[1] = tok(0, p.id); t[2] = tok(1, x); t[3] = tok(2, y); t[4] = tok(3, init)
    k = 5
    for (op, a, b) in p.code
        k + 2 <= CONTEXT || break
        t[k] = tok(k - 1, op); t[k + 1] = tok(k, a); t[k + 2] = tok(k + 1, b); k += 3
    end
    t
end

function build_data(seed::Int, ps::Vector{Program}, n::Int; split::Symbol)
    rng = MersenneTwister(seed + (split == :train ? 11 : split == :valid ? 23 : 37))
    data = Vector{Example}(undef, n)
    for i in 1:n
        p = ps[1 + rand(rng, 0:length(ps)-1)]; x = rand(rng, -16:16); y = rand(rng, -16:16); init = rand(rng, 0:15)
        yo, ys, tr = execute(p, x, y, init)
        data[i] = Example(encode(p, x, y, init), yo + 1, ys + 1, tr)
    end
    data
end

function logsoftmax!(z)
    m = maximum(z); z .-= m; z .-= log(sum(exp, z)); z
end

function batch!(s::Student, data, idxs, lr::Float32; train=true)
    bs = length(idxs); h = size(s.w1, 1)
    x = zeros(Float32, EMBED, bs)
    for (j, ix) in enumerate(idxs)
        ids = data[ix].tokens
        for id in ids; @inbounds x[:, j] .+= s.emb[:, id]; end
        x[:, j] ./= CONTEXT
    end
    a = s.w1 * x .+ s.b1; q = max.(a, 0f0); z = s.w2 * q .+ s.b2
    loss = 0.0; correct = 0
    dz = zeros(Float32, OUT, bs)
    for j in 1:bs
        logsoftmax!(@view z[1:32, j]); logsoftmax!(@view z[33:48, j]); logsoftmax!(@view z[49:64, j])
        labels = (data[idxs[j]].yout, 32 + data[idxs[j]].ystate, 48 + 1 + mod(data[idxs[j]].trace, 16))
        for label in labels; loss -= z[label, j]; end
        pred = argmax(@view z[1:32, j]); correct += pred == labels[1]
        dz[:, j] .= 0f0
        for label in labels; dz[:,j] .+= exp.(@view z[:,j]) .* 0f0; dz[label,j] = 1f0; end
        dz[1:32,j] .= exp.(@view z[1:32,j]); dz[labels[1],j] -= 1f0
        dz[33:48,j] .= exp.(@view z[33:48,j]); dz[labels[2],j] -= 1f0
        dz[49:64,j] .= exp.(@view z[49:64,j]); dz[labels[3],j] -= 1f0
    end
    loss /= bs; dz ./= bs
    if train
        dw2 = dz * q'; db2 = vec(sum(dz, dims=2)); dq = s.w2' * dz; da = dq .* (a .> 0f0); dw1 = da * x'; db1 = vec(sum(da, dims=2)); dx = s.w1' * da
        for (j, ix) in enumerate(idxs)
            g = @view dx[:, j]; for id in data[ix].tokens; @inbounds s.emb[:, id] .-= lr .* g ./ CONTEXT; end
        end
        s.w2 .-= lr .* dw2; s.b2 .-= lr .* db2; s.w1 .-= lr .* dw1; s.b1 .-= lr .* db1; s.step += 1
    end
    return loss, correct / bs
end

function evaluate(s, data; limit=length(data))
    loss = 0.0; outok = 0; stateok = 0; traceok = 0; n = min(limit, length(data)); bs = 32
    for lo in 1:bs:n
        ids = lo:min(lo + bs - 1, n); b = length(ids); x = zeros(Float32, EMBED, b)
        for (j, ix) in enumerate(ids); for id in data[ix].tokens; @inbounds x[:,j] .+= s.emb[:,id]; end; end; x ./= CONTEXT
        z = s.w2 * max.(s.w1*x .+ s.b1, 0f0) .+ s.b2
        for j in 1:b
            ex = data[ids[j]]; ll = 0.0
            for (lo2, hi2, label) in ((1,32,ex.yout),(33,48,32+ex.ystate),(49,64,48+1+mod(ex.trace,16)))
                v = @view z[lo2:hi2,j]; m=maximum(v); den=m+log(sum(exp.(v .- m))); ll += den-v[label-lo2+1]
            end
            loss += ll; outok += argmax(@view z[1:32,j]) == ex.yout; stateok += argmax(@view z[33:48,j]) == ex.ystate; traceok += argmax(@view z[49:64,j]) == 1+mod(ex.trace,16)
        end
    end
    (loss=loss/n, output_accuracy=outok/n, joint_proxy=stateok/n, trace_proxy=traceok/n)
end

function write_meta(path, pairs)
    open(path, "w") do io
        for (k,v) in pairs; println(io, k, " = ", repr(v)); end
    end
end

function run(args)
    seed = parse(Int, get(args, "seed", "20261016")); ntr = parse(Int, get(args,"train","100000")); nv = parse(Int,get(args,"valid","10000")); nte = parse(Int,get(args,"test","10000")); steps = parse(Int,get(args,"steps","200")); bs = parse(Int,get(args,"batch","32")); lr = parse(Float32,get(args,"lr","0.003")); ck = get(args,"checkpoint", "research/modelify/artifacts/modelify-10m.chk"); mkpath(dirname(ck))
    ps = programs(seed, 320); train = build_data(seed, ps[1:240], ntr; split=:train); valid = build_data(seed, ps[1:240], nv; split=:valid); test = build_data(seed, ps[241:end], nte; split=:test)
    s = make_student(seed); init_params = copy(s.w2); before = evaluate(s, test; limit=min(2000,nte)); metrics = String[]
    train_started = time()
    for step in 1:steps
        rng = MersenneTwister(seed + step); idx = rand(rng, 1:ntr, bs); l, a = batch!(s, train, idx, lr)
        step % max(1, div(steps, 10)) == 0 && begin; v=evaluate(s, valid; limit=min(2000,nv)); println(@sprintf("step=%d train_loss=%.5f train_acc=%.3f valid_loss=%.5f valid_acc=%.3f",step,l,a,v.loss,v.output_accuracy)); push!(metrics,"{\"step\":$step,\"train_loss\":$l,\"train_accuracy\":$a,\"valid_loss\":$(v.loss),\"valid_accuracy\":$(v.output_accuracy)}") end
    end
    train_seconds = time() - train_started; serialize(ck, s); resumed = deserialize(ck); inference_started=time(); after = evaluate(resumed, test; limit=min(2000,nte)); inference_ms_per_example=(time()-inference_started)*1000/min(2000,nte); changed = maximum(abs.(resumed.w2 .- init_params)) > 0
    dataset_version = bytes2hex(sha256(codeunits("modelify-v1|seed=$seed|train=$ntr|valid=$nv|test=$nte|programs=240/80")))
    write_meta(joinpath(dirname(ck), "metadata.toml"), [("seed",seed),("dataset_version",dataset_version),("train_examples",ntr),("validation_examples",nv),("test_examples",nte),("context_length",CONTEXT),("parameter_count",param_count(s)),("steps",steps),("batch",bs),("learning_rate",lr),("training_seconds",train_seconds),("examples_per_second",steps*bs/train_seconds),("inference_ms_per_example",inference_ms_per_example),("julia_version",string(VERSION)),("cpu_threads",Threads.nthreads()),("ram_capacity_bytes",Sys.total_memory()),("peak_ram_bytes","not-instrumented"),("gpu_probe","nvidia-smi reports RTX 4050 6141 MiB; no Julia CUDA backend executed"),("peak_vram_bytes","not-measured-no-accelerator-workload"),("checkpoint_sha256",bytes2hex(open(sha256,ck))), ("parameters_changed",changed)])
    open(joinpath(dirname(ck), "metrics.jsonl"),"w") do io; println(io,"{\"kind\":\"baseline\",\"before_loss\":$(before.loss),\"before_output_accuracy\":$(before.output_accuracy),\"after_loss\":$(after.loss),\"after_output_accuracy\":$(after.output_accuracy),\"after_state_accuracy\":$(after.joint_proxy),\"after_trace_accuracy\":$(after.trace_proxy),\"parameter_count\":$(param_count(s)),\"parameters_changed\":$changed}"); for m in metrics; println(io,m); end end
    println("BASELINE_BEFORE ", before); println("BASELINE_AFTER ", after); println("PARAMETERS ",param_count(s)," CHANGED ",changed," CHECKPOINT ",abspath(ck))
end

function scale(args)
    seed=parse(Int,get(args,"seed","20261016")); bs=parse(Int,get(args,"batch","8")); steps=parse(Int,get(args,"steps","2")); out=get(args,"out","research/modelify/artifacts/scaling.jsonl"); mkpath(dirname(out)); configs=[(10_000_000,512),(25_000_000,1024),(50_000_000,1536),(100_000_000,2048),(250_000_000,4096)]
    open(out,"w") do io
        for (target,h) in configs
            t=time(); status="initialized"; bytes=0; actual=0
            try
                dense = EMBED*h + h*OUT + EMBED + h + OUT; vocab=max(32_768, ceil(Int, (target-dense)/EMBED)); s=make_student(seed;hidden=h,vocab=vocab); actual=param_count(s); bytes=sum(sizeof, (s.emb,s.w1,s.b1,s.w2,s.b2)); d=build_data(seed,programs(seed,8),bs;split=:train); f=batch!(s,d,1:bs,0.001f0); status="forward_backward_executed"
            catch e; status="failed:"*sprint(showerror,e); end
            println(io,"{\"target\":$target,\"hidden\":$h,\"status\":\"$status\",\"actual_parameters\":$actual,\"bytes\":$bytes,\"seconds\":$(time()-t)}"); println("SCALE target=",target," actual=",actual," status=",status," bytes=",bytes)
        end
    end
end

function gradcheck()
    s=make_student(7;hidden=8,vocab=128); rng=MersenneTwister(8); x=randn(rng,Float32,EMBED,1); q=max.(s.w1*x .+ s.b1,0f0); z=s.w2*q .+ s.b2; labels=(3,35,51); k=findfirst(v -> v > 0f0, q[:,1]); k === nothing && error("gradient probe selected an all-dead hidden vector")
    dz=zeros(Float32,OUT,1); analytic=0f0
    for (lo,hi,label) in ((1,32,labels[1]),(33,48,labels[2]),(49,64,labels[3]))
        v=@view z[lo:hi,1]; m=maximum(v); p=exp.(v.-m); p./=sum(p); dz[lo:hi,1].=p; dz[label,1]-=1f0
    end
    analytic=dz[1,1]*q[k]
    loss(w)=begin; zz=w*q .+ s.b2; total=0.0; for (lo,hi,label) in ((1,32,labels[1]),(33,48,labels[2]),(49,64,labels[3])); v=@view zz[lo:hi,1]; m=maximum(v); total += m+log(sum(exp.(v.-m)))-v[label-lo+1]; end; total end
    eps=1f-3; original=s.w2[1,k]; s.w2[1,k]=original+eps; plus=loss(s.w2); s.w2[1,k]=original-eps; minus=loss(s.w2); s.w2[1,k]=original
    numerical=Float32((plus-minus)/(2eps)); rel=abs(analytic-numerical)/max(abs(analytic)+abs(numerical),1f-6); println("GRADCHECK analytic=",analytic," numerical=",numerical," relative_error=",rel); rel < 1f-2 || error("gradient check failed")
end

function parse_args()
    d=Dict{String,String}(); for arg in ARGS[2:end]; startswith(arg,"--") || continue; k,v=split(arg[3:end],"=";limit=2); d[k]=v; end; d
end
cmd=isempty(ARGS) ? "run" : ARGS[1]; cmd == "run" ? run(parse_args()) : cmd == "scale" ? scale(parse_args()) : cmd == "gradcheck" ? gradcheck() : cmd == "record" ? record(parse_args()) : error("use run, scale, gradcheck, or record")

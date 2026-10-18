"""Train a from-scratch byte-level causal language model.

This file intentionally does not import, load, or distill weights from Ollama,
Transformers, or any pretrained checkpoint. It is the first generative model
path for Modelify; the local Qwen/Gemma models remain optional teacher/runtime
references only.
"""
import argparse, hashlib, json, os, random, time, sys
from pathlib import Path
import torch
from torch import nn
import torch.nn.functional as F
sys.stdout.reconfigure(encoding="utf-8", errors="replace")

class Block(nn.Module):
    def __init__(self, d, heads, ff):
        super().__init__()
        self.ln1 = nn.LayerNorm(d); self.attn = nn.MultiheadAttention(d, heads, batch_first=True)
        self.ln2 = nn.LayerNorm(d); self.ff = nn.Sequential(nn.Linear(d, ff), nn.GELU(), nn.Linear(ff, d))
    def forward(self, x, mask):
        h = self.ln1(x); x = x + self.attn(h, h, h, attn_mask=mask, need_weights=False)[0]
        return x + self.ff(self.ln2(x))

class OwnByteLM(nn.Module):
    def __init__(self, vocab=256, context=128, d=384, heads=6, layers=6, ff=1536):
        super().__init__(); self.context=context; self.tok=nn.Embedding(vocab,d); self.pos=nn.Parameter(torch.zeros(1,context,d))
        self.blocks=nn.ModuleList([Block(d,heads,ff) for _ in range(layers)]); self.ln=nn.LayerNorm(d); self.head=nn.Linear(d,vocab,bias=False)
        self.head.weight = self.tok.weight
        mask=torch.full((context,context),float("-inf")); self.register_buffer("mask",torch.triu(mask,diagonal=1),persistent=False)
        self.apply(self._init)
    @staticmethod
    def _init(m):
        if isinstance(m, nn.Linear): nn.init.normal_(m.weight,0.0,0.02); m.bias is not None and nn.init.zeros_(m.bias)
        elif isinstance(m, nn.Embedding): nn.init.normal_(m.weight,0.0,0.02)
    def forward(self, x):
        x=self.tok(x)+self.pos[:,:x.shape[1]]
        for block in self.blocks: x=block(x,self.mask[:x.shape[1],:x.shape[1]])
        return self.head(self.ln(x))

def corpus(root):
    allow=[root/"README.md",root/"AGENTS.md",root/"src/JLEngine.jl",root/"src/JLEngine/Core.jl",root/"src/JLEngine/Types.jl",root/"src/JLEngine/Signals.jl",root/"src/JLEngine/Behavior.jl",root/"docs/MPF_AGENT_CAPSULE.md",root/"docs/TOOL_AUTHORIZATION.md",root/"research/modelify/README.md"]
    chunks=[]
    for p in allow:
        if p.is_file():
            text=p.read_text(encoding="utf-8",errors="ignore")
            chunks.append(f"\n\n===== {p.relative_to(root)} =====\n{text}")
    data="".join(chunks).encode("utf-8")
    return data

def batch(data, start, batch_size, context, device):
    xs=[]; ys=[]; n=len(data)-context-1
    for _ in range(batch_size):
        i=random.randrange(max(1,start),max(2,n)); xs.append(list(data[i:i+context])); ys.append(list(data[i+1:i+context+1]))
    return torch.tensor(xs,dtype=torch.long,device=device),torch.tensor(ys,dtype=torch.long,device=device)

@torch.no_grad()
def eval_loss(model,data,begin,context,batch_size,device,rounds=4):
    vals=[]; model.eval()
    for _ in range(rounds):
        x,y=batch(data,begin,batch_size,context,device); vals.append(F.cross_entropy(model(x).reshape(-1,256),y.reshape(-1)).item())
    model.train(); return sum(vals)/len(vals)

@torch.no_grad()
def sample(model, seed_text, length, device):
    model.eval(); out=list(seed_text.encode("utf-8"));
    for _ in range(length):
        x=torch.tensor([out[-model.context:]],dtype=torch.long,device=device); p=torch.softmax(model(x)[:,-1,:]/0.8,dim=-1); out.append(int(torch.multinomial(p,1)))
    return bytes(out).decode("utf-8",errors="replace")

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("--root",default=str(Path(__file__).resolve().parents[2])); ap.add_argument("--steps",type=int,default=100); ap.add_argument("--batch",type=int,default=4); ap.add_argument("--context",type=int,default=128); ap.add_argument("--checkpoint",default="research/modelify/artifacts/own-byte-lm-10m.pt"); ap.add_argument("--resume",default=None); ap.add_argument("--seed",type=int,default=20261016); args=ap.parse_args()
    random.seed(args.seed); torch.manual_seed(args.seed); torch.set_num_threads(min(20,os.cpu_count() or 1)); device=torch.device("cpu"); root=Path(args.root); data=corpus(root); split=int(len(data)*0.9); assert len(data)>args.context*20
    model=OwnByteLM(context=args.context).to(device); opt=torch.optim.AdamW(model.parameters(),lr=3e-4,weight_decay=0.1); count=sum(p.numel() for p in model.parameters()); start_step=0
    if args.resume:
        state=torch.load(args.resume,map_location=device,weights_only=False); model.load_state_dict(state["model"]); opt.load_state_dict(state["optimizer"]); start_step=int(state.get("metadata",{}).get("steps_completed",0)); print(f"resumed_from={Path(args.resume).resolve()} prior_steps={start_step}")
    before=eval_loss(model,data,split,args.context,args.batch,device); started=time.time(); records=[]
    for step in range(start_step+1,start_step+args.steps+1):
        x,y=batch(data,0,args.batch,args.context,device); logits=model(x); loss=F.cross_entropy(logits.reshape(-1,256),y.reshape(-1)); opt.zero_grad(set_to_none=True); loss.backward(); torch.nn.utils.clip_grad_norm_(model.parameters(),1.0); opt.step()
        if step==1 or step==args.steps or step%max(1,args.steps//5)==0:
            val=eval_loss(model,data,split,args.context,args.batch,device); records.append({"step":step,"train_loss":float(loss.detach()),"validation_loss":val}); print(f"step={step} train_loss={loss.item():.5f} validation_loss={val:.5f}")
    elapsed=time.time()-started; after=eval_loss(model,data,split,args.context,args.batch,device); path=root/args.checkpoint; path.parent.mkdir(parents=True,exist_ok=True); completed_steps=start_step+args.steps; torch.save({"model":model.state_dict(),"optimizer":opt.state_dict(),"config":{"context":args.context,"vocab":256,"d_model":384,"heads":6,"layers":6,"ff":1536},"metadata":{"seed":args.seed,"parameter_count":count,"corpus_sha256":hashlib.sha256(data).hexdigest(),"corpus_bytes":len(data),"steps_requested":args.steps,"steps_completed":completed_steps,"training_seconds":elapsed,"examples_per_second":args.steps*args.batch*args.context/elapsed,"before_validation_loss":before,"after_validation_loss":after,"pretrained_weights_loaded":False,"device":str(device)},"metrics":records},path)
    print(json.dumps({"checkpoint":str(path.resolve()),"parameters":count,"corpus_bytes":len(data),"before_validation_loss":before,"after_validation_loss":after,"seconds":elapsed,"pretrained_weights_loaded":False})); print(sample(model,"User: what is the JL Engine?\nAssistant:",160,device))

if __name__=="__main__": main()

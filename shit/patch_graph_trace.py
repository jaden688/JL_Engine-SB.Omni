from pathlib import Path
from datetime import datetime
p=Path(r'C:\Users\J_lin\Desktop\SB.Omni Ascension\JL_Engine-CLEAN-TEST\JL_Engine-SB.Omni\BYTE\src\ui.html')
s=p.read_text(encoding='utf-8')
original=s
def change(old,new):
 global s
 count=s.count(old)
 if count!=1: raise RuntimeError(f'Expected one match, found {count}: {old[:75]}')
 s=s.replace(old,new,1)
change("const webulaKinds={tree:false,include:false,import:false,external:false,package:false,\n  binds:false,feeds:false,related:false,calls:false,manual_dep:false};",
"const webulaKinds={tree:false,include:true,import:true,external:true,package:true,\n  binds:true,feeds:true,related:true,calls:true,manual_dep:true};")
change("function webulaLinkColor(edge){\n const rgba=webulaKindColors[edge.kind]||webulaKindColors.tree;\n const opacity=Math.min(1,Math.max(.03,Math.max(.45,webulaVisual.linkOpacity)*(edge.kind==='tree'?1:1.65)));\n return 'rgba('+rgba[0]+','+rgba[1]+','+rgba[2]+','+opacity+')';\n}\nfunction webulaLinkWidth(edge){\n return Math.max(.95,webulaVisual.linkWidth*(edge.kind==='tree'?1:1.7));\n}",
"""let webulaTraceNodes=new Set(),webulaTraceEdges=new Set();
function webulaTraceId(node){return typeof node==='object'?node?.id:node;}
function webulaLinkColor(edge){
 const rgba=webulaKindColors[edge.kind]||webulaKindColors.tree;
 const active=webulaPulseArmed&&webulaTraceEdges.size>0;
 const selected=active&&webulaTraceEdges.has(edge);
 const opacity=active?(selected?1:.10):Math.min(1,Math.max(.72,webulaVisual.linkOpacity)*(edge.kind==='tree'?.8:1.2));
 return 'rgba('+rgba[0]+','+rgba[1]+','+rgba[2]+','+opacity+')';
}
function webulaLinkWidth(edge){
 const active=webulaPulseArmed&&webulaTraceEdges.size>0;
 return active?(webulaTraceEdges.has(edge)?Math.max(3.5,webulaVisual.linkWidth*3):.55):
  Math.max(1.8,webulaVisual.linkWidth*(edge.kind==='tree'?1:2));
}
function webulaTraceHighlight(){
 if(!webulaGraph)return;
 webulaGraph.linkColor(webulaLinkColor).linkWidth(webulaLinkWidth);
 webulaGraph.nodeThreeObject(n=>webulaNodeObject(n));
}""")
change("function webulaTraceCancel(){\n webulaPulseRun++;\n for(const handle of webulaPulseTimers)clearTimeout(handle);\n webulaPulseTimers=[];\n}",
"""function webulaTraceCancel(){
 webulaPulseRun++;
 for(const handle of webulaPulseTimers)clearTimeout(handle);
 webulaPulseTimers=[];
 webulaTraceNodes.clear();webulaTraceEdges.clear();
 webulaTraceHighlight();
}""")
change(" webulaLastTrace={start:source,nodes:visited.size,edges:visitedEdges.size,levels:waves.length};",
""" webulaTraceNodes=visited;
 webulaTraceEdges=visitedEdges;
 webulaTraceHighlight();
 webulaLastTrace={start:source,nodes:visited.size,edges:visitedEdges.size,levels:waves.length};""")
change(" webulaGraph.linkDirectionalParticleWidth(2.8);\n webulaGraph.linkDirectionalParticleSpeed(.016);",
" webulaGraph.linkDirectionalParticleWidth(4.5);\n webulaGraph.linkDirectionalParticleSpeed(.012);")
change("   for(const edge of edges){\n    try{webulaGraph.emitParticle(edge);}",
"   for(const edge of edges){\n    try{webulaGraph.emitParticle(edge);}")
change(" const color=webulaColors[node.type]||webulaColors.file;\n const radius=Math.max(1,webulaVisual.nodeSize)*",
" const highlighted=webulaPulseArmed&&webulaTraceNodes.has(node.id);\n const color=highlighted?'#fff6c4':(webulaColors[node.type]||webulaColors.file);\n const radius=Math.max(1,webulaVisual.nodeSize)*(highlighted?1.35:1)*")
change("new THREE.MeshPhongMaterial({color,emissive:color,emissiveIntensity:.45,shininess:85})",
"new THREE.MeshPhongMaterial({color,emissive:color,emissiveIntensity:highlighted?1.3:.45,shininess:85})")
change("opacity:Math.min(.9,webulaVisual.nodeGlow*.42)",
"opacity:highlighted?1:Math.min(.9,webulaVisual.nodeGlow*.42)")
change("   webulaGraph.linkDirectionalParticleWidth(webulaPulseArmed?2.8:1);",
"   webulaGraph.linkDirectionalParticleWidth(webulaPulseArmed?4.5:1);")
if s==original:raise RuntimeError('no change')
backup=p.parent.parent.parent/'shit'/('ui.before-graph-trace-'+datetime.now().strftime('%Y%m%d_%H%M%S')+'.html.bak')
backup.write_text(original,encoding='utf-8')
p.write_text(s,encoding='utf-8')
print('PATCHED',p,'BACKUP',backup)

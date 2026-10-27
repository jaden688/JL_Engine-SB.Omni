
/* ====== STATE ====== */
const tabs=[];  // {path, content, dirty, model(null)}
let activeTab=-1, currentImgB64=null, currentImgMime=null, ctxTarget=null;
const termHistory=[], termOutputBuf=[];
let termHistIdx=-1, termMode='telemetry';
let collapsedDirs=new Set();
let ws;
let fileViewerActive=false; // new flag

/* ====== DOM REFS ====== */
const $=id=>document.getElementById(id);
const chat=$('chat'), chatInput=$('chat-input'), gearVal=$('gear-val'), modeVal=$('mode-val');
const fileInput=$('file-input'), attachIcon=$('attach-icon'), modelSelect=$('model-select');
const agentSelect=$('agent-select'), codeEditor=$('code-editor'), editorEmpty=$('editor-empty');
const tabBar=$('tab-bar'), terminal=$('terminal'), termInput=$('term-input');
const searchInput=$('search-input'), searchResults=$('search-results');
const sbFile=$('sb-file'), sbPos=$('sb-pos'), sbLang=$('sb-lang'), sbStatus=$('sb-status');
const ctxMenu=$('ctx-menu');

const MODEL_ALIASES = {
  'x-ai/grok-2': 'x-ai/grok-4.3',
  'x-ai/grok-2-1212': 'x-ai/grok-4.3',
  'x-ai/grok-2-mini': 'x-ai/grok-4.3',
  'x-ai/grok-3': 'x-ai/grok-4.3',
  'x-ai/grok-3-mini': 'x-ai/grok-4.3',
  'x-ai/grok-4.1-fast': 'x-ai/grok-4.3',
  'poolside': 'poolside/laguna-xs-2.1',
  'poolside/laguna': 'poolside/laguna-xs-2.1',
  'poolside/laguna-xs.2': 'poolside/laguna-xs-2.1',
  'poolside/laguna-xs.2:free': 'poolside/laguna-xs-2.1:free',
  'anthropic/claude-3.7-sonnet': 'anthropic/claude-sonnet-4.6',
  'anthropic/claude-3.5-sonnet': 'anthropic/claude-sonnet-4.5'
};
function normalizeModelId(model){
  return MODEL_ALIASES[model] || model;
}


/* Backend state is server-owned, not browser-owned. A selected option is not
   proof of a successful API response. This badge distinguishes both. */
let _backendConfirmed=null;
function ensureModelValue(sel,model){
 if(!sel||!model)return;
 if(!Array.from(sel.options).some(opt=>opt.value===model)){
  const opt=document.createElement('option');
  opt.value=model;opt.textContent=model+' (Selected server model)';
  const custom=sel.querySelector('option[value="custom"]');
  if(custom&&custom.parentNode)custom.parentNode.insertBefore(opt,custom);
  else sel.appendChild(opt);
 }
 sel.value=model;
}
function syncBackendState(data){
 if(!data||!data.model)return;
 _backendConfirmed={...data};
 const m=String(data.model);
 for(const id of ['model-select','cfg-current-model','settings-model']){
  ensureModelValue($(id),m);
 }
 const live=$('backend-live');
 if(live){
  const provider=data.provider==='ollama'?'Ollama / Local':'OpenRouter';
  const last=data.last_response_model||'none yet';
  const status=data.last_request_status||'not_requested';
  const lastResponse=data.last_response_status==='confirmed'
    ?' · Last reply: '+last
    :' · No verified reply yet';
  live.textContent=(status==='sent'?'⟳ Sending':'● Active')+' via '+provider;
  live.title='SELECTED: '+m+'\\nROUTE: '+provider+
    '\\nLAST REQUEST: '+(data.last_request_model||'none')+
    '\\nSTATUS: '+status+'\\nLAST VERIFIED REPLY: '+last;
  live.classList.toggle('verified',data.last_response_status==='confirmed' && last===m);
  live.classList.toggle('pending',status==='sent');
  live.classList.toggle('failed',status==='failed');
  const reported=data.last_reported_model||'not disclosed by provider';
  live.title+='\\nPROVIDER-REPORTED MODEL: '+reported;
  const mismatch=data.last_reported_model && data.last_response_status==='confirmed' &&
                 data.last_response_model===m && data.last_reported_model!==m;
  if(mismatch){
    live.textContent='⚠ Provider reported different model';
    live.classList.add('failed');
  }
    live.dataset.model=m;
  live.dataset.provider=provider;
  live.dataset.lastResponse=last;
  if(!mismatch && data.last_response_status==='confirmed' && data.last_request_status==='responded'){
    live.textContent='✓ '+provider+' · responded';
  }
  // User can inspect the precise last-response model by hovering.
 }
 const top=$('model-select');
 if(top)top.classList.remove('backend-unconfirmed');
  // Main model changes are reflected in all model role controls from the server's confirmed state.
  if(data.model_roles){
    for(const [key,id] of Object.entries({brain_model:'cfg-brain-model',tool_model:'cfg-tool-model',reviewer_model:'cfg-reviewer-model'})){
      if(data.model_roles[key])ensureModelValue($(id),String(data.model_roles[key]));
    }
  }
 const p=$('cfg-active-provider');
 if(p){ensureModelValue(p,data.provider);p.title='Effective chat route is selected by the active model. Direct provider setting alone does not reroute requests.';}
 localStorage.setItem('sb_model',m);
}
function requestBackendSelection(model){
 model=normalizeModelId(String(model||'').trim());
 if(!model || model==='custom')return;
 const live=$('backend-live');
 if(live){live.textContent='⟳ Switching backend…';live.classList.add('pending');}
 $('model-select').classList.add('backend-unconfirmed');
 send({type:'model_change',model});
}
function backendRejected(data){
 const model=data.model||_backendConfirmed?.model;
 if(_backendConfirmed)syncBackendState(_backendConfirmed);
 termPrint('✕ Model selection rejected: '+String(data.text||'unknown error'),'error');
 if($('backend-live')){$('backend-live').classList.add('failed');$('backend-live').title=String(data.text||'Model change rejected');}
 if(model)ensureModelValue($('model-select'),model);
}

/* ====== WEBSOCKET ====== */
let _isGenerating = false;
function _setGenerating(v){
  _isGenerating=v;
  const btn=$('stop-btn');
  if(btn) btn.style.display=v?'inline-flex':'none';
}
function abortGeneration(){
  send({type:'stop_generation'});
  _setGenerating(false);
  _toolActiveClear();
}
function connect(){
  ws=new WebSocket((location.protocol==='https:'?'wss://':'ws://')+location.host+'/ws');
  ws.onopen=()=>{sbStatus.textContent='● Connected';sbStatus.style.color='var(--green)';loadAgents();
    // Never push a stale localStorage selection over the server on reconnect.
    send({type:'backend_get'});
  };
  ws.onclose=()=>{sbStatus.textContent='● Disconnected';sbStatus.style.color='#f44';_setGenerating(false);setTimeout(connect,1500);};
  ws.onmessage=e=>{
    const d=JSON.parse(e.data);
    tracePrint(d);
    if(d.type==='backend_state'){
      syncBackendState(d);
    }
    else if(d.type==='backend_error'){
      backendRejected(d);
    }
    else if(d.type==='ui_update'){
      gearVal.textContent=d.gear;
      modeVal.textContent=d.modes.join(' · ');
      termPrint('◈ Engine state: gait=' + d.gear + ' | modes=' + d.modes.join(' · '), 'info');
    }
    else if(d.type==='confirm'){
      _setGenerating(false);
      termPrint('⚠️ Confirmation required: ' + (d.text || ''), 'warn');
      _displayApprovalModal(d.id, d.text, d.tool_name || d.name || 'Action Confirmation');
    }
    else if(d.type==='spark'){
      _setGenerating(false);
      _toolActiveClear();
      appendChat('<div class="msg spark">'+marked.parse(d.text)+'</div>');
      termPrint('✓ Spark turn complete. Response added to chat.', 'success');
    }
    else if(d.type==='tool'){
      appendChat('<div class="tool">⚡ '+d.text+'</div>');
      termPrint('⚡ ' + d.text, 'warn');
    }
    else if(d.type==='tool_start'){
      _toolActiveStart(d.name);
      termPrint('⚡ Running tool ' + d.name + '...', 'warn');
    }
    else if(d.type==='tool_done'){
      _toolActiveDone(d.name,d.preview,d.elapsed_ms);
      termPrint('✓ Tool ' + d.name + ' completed in ' + d.elapsed_ms + 'ms. Preview: ' + d.preview, 'success');
    }
    else if(d.type==='tool_error'){
      appendChat('<div class="tool_error">'+d.text+'</div>');
      _toolActiveClear();
      termPrint('✗ Tool ' + (d.name||'error') + ' failed: ' + d.text, 'err');
    }
    else if(d.type==='thinking'){
      _setGenerating(true);
      if(d.delta && window._lastThinkId){
        const el=document.getElementById(window._lastThinkId);
        if(el){
          const body=el.querySelector('.think-body');
          if(body){
            if(body.textContent==='🧠 Reasoning…'){
              body.textContent='';
            }
            body.textContent+=d.text;
          }
          if(!el.classList.contains('expanded')){
            el.classList.add('expanded');
            const toggle=el.querySelector('.think-toggle');
            if(toggle) toggle.textContent='▼ collapse';
          }
        }
      } else {
        termPrint('🧠 Thinking: ' + (d.text||''), 'thought');
        const id='think-'+Date.now();
        appendChat(`<div class="thinking-bubble" id="${id}">
          <div class="think-header" onclick="toggleThink('${id}')">
            <span class="think-icon">🧠</span>
            <span class="think-label">Thinking...</span>
            <span class="think-toggle">▶ expand</span>
          </div>
          <div class="think-body">${escHtml(d.text||'')}</div>
        </div>`);
        window._lastThinkId = id;
      }
    }
    else if(d.type==='thinking_done'){
      termPrint('🧠 Thinking complete (' + (d.chars||0) + ' chars):\n' + (d.text||''), 'thought');
      const id = window._lastThinkId;
      if(id){
        const el=document.getElementById(id);
        if(el){
          if(d.has_reasoning){
            el.classList.add('done');
            el.querySelector('.think-label').textContent='Reasoning trace (' + (d.chars||'?') + ' chars)';
            const isExpanded = el.classList.contains('expanded');
            el.querySelector('.think-toggle').textContent = isExpanded ? '▼ collapse' : '▶ expand';
            if(d.text) el.querySelector('.think-body').textContent=d.text;
          } else {
            el.remove();
          }
        }
      }
    }
    else if(d.type==='webula_project_state'){webulaProjectState(d);}
    else if(d.type==='builder_tree'){webulaReceiveTree(d.files,d.file_sizes);if(webulaSource==='engine')renderTree(d.files);}
    else if(d.type==='builder_dependencies'){webulaReceiveDependencies(d);}
    else if(d.type==='webula_manual_links'){webulaReceiveManual(d);}
    else if(d.type==='webula_links_error'){termPrint('Webula binding error: '+d.text,'error');}
    else if(d.type==='builder_file'){onFileLoaded(d.content);}
    else if(d.type==='builder_output'){termPrint(d.output,'info');}
    else if(d.type==='terminal_data'){window._bottomPty?.write(d.data||'');}
    else if(d.type==='terminal_status'){webulaTerminalStatus(d);}
    else if(d.type==='terminal_output'){termPrint(d.output);}
    else if(d.type==='agents_list'){populateAgents(d.agents);setTimeout(loadFileTree,400);}
    else if(d.type==='agent_changed'){
      agentSelect.value=d.agent;
      const detail='Agent initialized: '+String(d.agent||'unknown')+' ('+Number(d.json_bytes||0)+' JSON bytes)';
      appendChat('<div class="tool">✓ '+escHtml(detail)+'</div>');
      termPrint('✓ '+detail+' loaded from '+String(d.file||''),'success');
    }
    else if(d.type==='search_results'){showSearchResults(d.results,d.query);}
    else if(d.type==='settings_all_status'){
      const MAP={
        openrouter: ['openrouter-key-status', 'openrouter-key-status-api'],
        gemini:     ['gemini-key-status'],
        openai:     ['openai-key-status'],
        xai:        ['xai-key-status'],
        cerebras:   ['cerebras-key-status'],
        github:     ['github-key-status'],
      };
      for(const[provider,badgeIds] of Object.entries(MAP)){
        const s=d.keys&&d.keys[provider];
        for(const badgeId of badgeIds){
          const el=$(badgeId);if(!el)continue;
          if(s&&s.has_key){el.textContent='SET ('+s.key_preview+')';el.className='sm-badge ok';}
          else{el.textContent='NOT SET';el.className='sm-badge missing';}
        }
      }
      if(d.keys&&d.keys['ollama_url']&&$('settings-ollama-url')){
        const v = d.keys['ollama_url'].value;
        if(v && !$('settings-ollama-url').value) $('settings-ollama-url').value = v;
      }
      if(d.keys&&d.keys['require_confirm']&&$('settings-require-confirm')){
        $('settings-require-confirm').checked = !!d.keys['require_confirm'].value;
      }
      if(d.keys&&d.keys['tool_timeout']&&$('settings-tool-timeout')){
        $('settings-tool-timeout').value = d.keys['tool_timeout'].value || '120';
      }
      if(d.keys&&d.keys['api_timeout']&&$('settings-api-timeout')){
        $('settings-api-timeout').value = d.keys['api_timeout'].value || '120';
      }
      if(d.keys&&d.keys['max_loops']&&$('settings-max-loops')){
        $('settings-max-loops').value = d.keys['max_loops'].value || '20';
      }
    }
    else if(d.type==='open_settings'){
      openSettings(d.tab || 'system');
    }
    else if(d.type==='history_list'){_renderHistoryList(d.sessions);}
    else if(d.type==='session_turns'){_renderSessionTurns(d.turns);}
    else if(d.type==='telemetry_update'){
      _applyTelemetry(d);
      termPrint('◈ Telemetry: stability=' + d.stability_score + ' | drift=' + d.drift_pressure, 'info');
    }
    else if(d.type==='tokens'){
      _applyTokens(d);
      termPrint('⛃ Tokens: +' + d.last_total + ' this call (prompt ' + d.last_prompt + ', completion ' + d.last_completion + ') → session ' + d.session_total + ' over ' + d.calls + ' calls', 'info');
    }
    else if(d.type==='forge_start'){
      _forgeStart(d);
      termPrint('🛠 Forge started: forging tool "' + (d.name||d.tool_name||'?') + '"...', 'forge');
    }
    else if(d.type==='forge_line'){
      _forgeLine(d);
      termPrint('🛠 [forge stream] ' + d.text, 'forge');
    }
    else if(d.type==='forge_done'){
      _forgeDone(d);
      termPrint('✓ Forge complete! Tool "' + (d.name||d.tool_name||'?') + '" compiled and registered. (' + d.total_lines + ' lines generated)', 'success');
    }
    else if(d.type==='forge_resubmit_result'){_forgeResubmitResult(d);}
    else if(d.type==='cognitive'){_handleCognitive(d);}
    else if(d.type==='text'){}
    else if(d.type==='function'){}
    else if(d.type==='image_url'){}
    else if(d.type==='agent_thought'){
      termPrint('🧠 ' + (d.thought || d.text || ''), 'cog-thought');
      _missionThought(d);
    }
    else if(d.type==='browser_result'){
      _bcApplyResult(d);
    }
    else if(d.type==='error'){
      termPrint('✕ Error: ' + (d.message || d.error || JSON.stringify(d)), 'error');
    }
    else if(d.type==='mind_node_update'){
      _mindApplyNodeUpdate(d);
    }
    else if(d.type==='mission_done'){
      _missionDone(d);
    }
    else if(d.type==='mission_frame'){
      _missionApplyFrame(d);
    }
    else if(d.type==='mission_plan'){
      _missionApplyPlan(d);
    }
    else if(d.type==='mission_step_append'){
      _msnAppendStep(d.text, d.index);
    }
    else if(d.type==='mission_step_update'){
      _msnUpdateStep(d.index, d.status, d.error);
    }
    else if(d.type==='mission_thought'){
      _missionThought(d);
    }
    else if(d.type==='stealth_frame'){
      _bcApplyFrame(d);
    }
    else if(d.type==='tool_call'){
      _toolActiveStart(d.tool || d.name || 'tool');
      termPrint('🔧 [tool_call] ' + (d.tool || d.name || '') + ': ' + JSON.stringify(d.args || {}), 'cog-tool-start');
    }
    else if(d.type==='tool_result'){
      _toolActiveDone(d.tool || d.name || 'tool', JSON.stringify(d.result || '').slice(0, 80), d.elapsed_ms || 0);
      termPrint('✅ [tool_result] ' + (d.tool || d.name || '') + ' (' + (d.elapsed_ms || 0) + 'ms)', 'cog-tool-done');
    }
    else if(d.type==='mind_graph'){
      _mindApplyGraph(d);
    }
  };
}

/* ====== COGNITIVE CONSOLE — live engine feed ====== */
function _handleCognitive(d){
  const ev = d.event;
  if(ev === 'thought'){
    termPrint('🧠 ' + (d.text || ''), 'cog-thought');
  } else if(ev === 'state'){
    termPrint('⚡ ENGINE STATE', 'cog-state-label');
    const lines = [
      '   gait      → ' + (d.gait || '—'),
      '   rhythm    → ' + (d.rhythm || '—'),
      '   aperture  → ' + (d.aperture || '—'),
      '   behavior  → ' + (d.behavior || '—'),
      '   drift     → ' + (d.drift || '—'),
    ];
    lines.forEach(l => termPrint(l, 'cog-state'));
  } else if(ev === 'tool'){
    if(d.status === 'start')        termPrint('🔧 [tool] ' + d.name + ' — ' + (d.detail || ''), 'cog-tool-start');
    else if(d.status === 'done')    termPrint('✅ [tool] ' + d.name + ' — ' + (d.detail || ''), 'cog-tool-done');
    else if(d.status === 'error')   termPrint('❌ [tool] ' + d.name + ' — ' + (d.detail || ''), 'cog-tool-error');
    else if(d.status === 'called')  termPrint('🔧 [tool] ' + d.name + ' — ' + (d.detail || ''), 'cog-tool-called');
  } else if(ev === 'forge'){
    if(d.status === 'start')        termPrint('🛠 [forge] ' + d.name + ' — ' + (d.detail || ''), 'cog-forge-start');
    else if(d.status === 'done')    termPrint('🛠 [forge] ' + d.name + ' — ' + (d.detail || ''), 'cog-forge-done');
  } else if(ev === 'api'){
    if(d.status === 'request')      termPrint('🌐 [api] ' + d.model + ' — iter ' + (d.detail || ''), 'cog-api');
    else if(d.status === 'switch')  termPrint('🌐 [api] model → ' + d.model, 'cog-api');
    else if(d.status === 'error')   termPrint('🌐 [api] ' + d.model + ' — ' + (d.detail || ''), 'cog-tool-error');
  } else if(ev === 'turn_recorded'){
    termPrint('─ turn recorded: stability=' + (d.stability||0).toFixed(3) + ' | reply=' + (d.reply_len||0) + ' chars', 'cog-divider');
  } else if(ev === 'turn_complete'){
    termPrint('─ turn complete: stability=' + (d.stability||0).toFixed(3) + ' | reply=' + (d.reply_len||0) + ' chars', 'cog-divider');
  }
}

function send(obj){ws&&ws.readyState===1&&ws.send(JSON.stringify(obj));}

/* ====== TOOL ACTIVE INDICATOR ====== */
let _toolTimer = null, _toolStartMs = 0;
function _toolActiveStart(name){
  const bar=$('tool-active-bar'), nm=$('tool-active-name'), tm=$('tool-active-timer');
  if(!bar)return;
  nm.textContent = name;
  tm.textContent = '0s';
  bar.classList.add('visible');
  _toolStartMs = Date.now();
  clearInterval(_toolTimer);
  _toolTimer = setInterval(()=>{
    const s = ((Date.now()-_toolStartMs)/1000).toFixed(1);
    if(tm) tm.textContent = s+'s';
  }, 200);
}
function _toolActiveDone(name, preview, elapsed_ms){
  _toolActiveClear();
  const sec = (elapsed_ms/1000).toFixed(2);
  appendChat(`<div class="tool" style="opacity:0.75;">✓ <b>${escHtml(name)}</b> (${sec}s) — ${escHtml(preview)}</div>`);
}
function _toolActiveClear(){
  clearInterval(_toolTimer); _toolTimer=null;
  const bar=$('tool-active-bar');
  if(bar) bar.classList.remove('visible');
}

/* ====== SESSION HISTORY ====== */
function openHistory(){
  $('history-overlay').classList.add('visible');
  $('history-session-list').innerHTML='<div class="hm-empty">Loading...</div>';
  $('history-turn-view').innerHTML='<div class="hm-empty">Select a session to view turns.</div>';
  send({type:'get_history'});
}
function closeHistory(){$('history-overlay').classList.remove('visible');}
function _renderHistoryList(sessions){
  const el=$('history-session-list');
  if(!sessions||sessions.length===0){el.innerHTML='<div class="hm-empty">No sessions found.</div>';return;}
  el.innerHTML=sessions.map(s=>{
    const d=new Date(parseInt(s.session_id)*1000);
    const dateStr=isNaN(d)?s.started_at:d.toLocaleString();
    const ended=s.ended_at?'ended':' <span style="color:var(--green)">● live</span>';
    return `<div class="hm-session-row" onclick="loadHistorySession('${escHtml(s.session_id)}',this)">
      <div style="font-size:10px;color:var(--text)">${escHtml(s.session_id)}</div>
      <div class="hm-session-date">${dateStr}</div>
      <div class="hm-session-events">${s.events||0} events${ended}</div>
    </div>`;
  }).join('');
}
function loadHistorySession(sid, rowEl){
  document.querySelectorAll('.hm-session-row').forEach(r=>r.classList.remove('active'));
  if(rowEl) rowEl.classList.add('active');
  $('history-turn-view').innerHTML='<div class="hm-empty">Loading...</div>';
  send({type:'load_session',session_id:sid});
}
function _renderSessionTurns(turns){
  const el=$('history-turn-view');
  if(!turns||turns.length===0){el.innerHTML='<div class="hm-empty">No turn data for this session.</div>';return;}
  el.innerHTML=turns.map(t=>{
    const role=t.role||'?';
    let content=t.content||'';
    // Try to extract a human-readable snippet from the JSON payload
    try{
      const d=JSON.parse(content);
      if(role==='turn_complete') content=`👤 ${d.user_preview||''}\n⚡ reply: ${d.reply_len||0} chars, ${d.tool_loops||0} tool loops, ${d.elapsed_ms||0}ms`;
      else if(role==='tool_call') content=`🔧 ${d.tool_name||'?'} — args: ${JSON.stringify(d.args||{}).slice(0,120)}`;
      else if(role==='tool_result') content=`✓ ${d.tool_name||'?'} (${d.elapsed_ms||0}ms)${d.is_error?' ❌':''}`;
      else if(role==='ws_in') content=`← ${d.msg_type||'?'}: ${d.text_preview||''}`;
      else content=JSON.stringify(d).slice(0,300);
    }catch(e){}
    const roleLabel={'turn_complete':'TURN','tool_call':'TOOL','tool_result':'RESULT','ws_in':'IN'}[role]||role.toUpperCase();
    const roleColor={'turn_complete':'var(--green)','tool_call':'var(--blue)','tool_result':'var(--dim)','ws_in':'var(--pink)'}[role]||'var(--text)';
    return `<div class="hm-turn ${role}" style="border-left-color:${roleColor}">
      <div class="hm-turn-meta"><span style="color:${roleColor}">${roleLabel}</span> · turn ${t.loop_iter||0} · ${t.ts.slice(0,19)}</div>
      <div class="hm-turn-content">${escHtml(first200(content))}</div>
    </div>`;
  }).join('');
  el.scrollTop=el.scrollHeight;
}
function first200(s){return s.length>300?s.slice(0,300)+'…':s;}

/* ====== ENGINE MODE TOGGLE ====== */
let engineMode = true; // true = full tools, false = chat only
function toggleEngineMode(){
  engineMode = !engineMode;
  const btn = $('mode-toggle');
  if(engineMode){
    btn.textContent = '⚡ ENGINE';
    btn.classList.remove('chat-only');
    btn.title = 'ENGINE mode — full tool access. Click to switch to CHAT only.';
    appendChat('<div class="msg tool" style="color:var(--green);">⚡ Engine mode ON — tools active.</div>');
  } else {
    btn.textContent = '💬 CHAT';
    btn.classList.add('chat-only');
    btn.title = 'CHAT mode — talk only, no tools. Click to enable ENGINE mode.';
    appendChat('<div class="msg tool" style="color:#ff8800;">💬 Chat mode ON — tools locked. SparkByte will just talk.</div>');
  }
}

/* WEBULA RELATIONSHIP ENGINE V1: dependency graph and persistent user bindings */
let webulaDependencyLinks=[];
let webulaExternalNodes=[];
let webulaDependencyMap={};
let webulaManualLinks=[];
let webulaDependencyStats={};
let webulaSelectedNode=null;
let webulaSelectedLink=null;
let webulaPendingBindSource=null;
const webulaKindColors={tree:[74,121,166],include:[255,166,80],import:[77,234,180],
  external:[150,113,240],package:[242,112,186],
  binds:[254,209,85],feeds:[255,98,110],related:[103,199,250],
  calls:[226,153,255],manual_dep:[247,147,87]};
// All links are indexed, but default viewport begins as floating unconnected nodes.
// Existing filters and relationship renderers remain unchanged when toggled on.
const webulaKinds={tree:false,include:true,import:true,external:true,package:true,
  binds:true,feeds:true,related:true,calls:true,manual_dep:true};
let webulaTraceNodes=new Set(),webulaTraceEdges=new Set();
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
}
function webulaLinkLabel(edge){
 const src=typeof edge.source==='object'?edge.source.id:edge.source;
 const dst=typeof edge.target==='object'?edge.target.id:edge.target;
 return (edge.kind||'link')+': '+src+' → '+dst+(edge.spec?' ('+edge.spec+')':'');
}
function webulaToggleRelations(force){
 const p=$('wb-rel-panel');
 p.hidden=typeof force==='boolean'?!force:!p.hidden;
 $('wb-rel-toggle').setAttribute('aria-expanded',String(!p.hidden));
}
function webulaToggleKind(kind,yes){
 if(!Object.prototype.hasOwnProperty.call(webulaKinds,kind))return;
   webulaKinds[kind]=yes;
 webulaTraceCancel();
 webulaGraphSignature='';
 webulaRender(true);
}
function webulaRequestRelations(){
 if(webulaSource!=='engine')return;
 const info=$('wb-rel-stats');
 if(info)info.textContent='Scanning project imports and includes…';
 // Restore saved links FIRST, before the heavier dependency scan.
 send({type:'builder_cmd',cmd:'webula_load_links'});
 send({type:'builder_cmd',cmd:'parse_dependencies'});
}
function webulaReceiveDependencies(data){
 if(!data||!Array.isArray(data.links))return;
 webulaDependencyLinks=data.links;
 webulaExternalNodes=Array.isArray(data.external_nodes)?data.external_nodes:[];
 webulaDependencyMap=data.dependency_map||{};
 webulaDependencyStats=data.stats||{};
 const st=webulaDependencyStats;
 const info=$('wb-rel-stats');
   if(info)info.textContent=(st.files_parsed||0)+' code/manifest files parsed · '+(st.internal||0)+
   ' internal links · '+(st.external_packages||0)+' external packages · '+
   (st.total_links||0)+' total relations detected';
 webulaGraphSignature='';
 webulaRender(true);
}
function webulaReceiveManual(data){
 webulaManualLinks=Array.isArray(data.links)?data.links.filter(x=>x&&x.source&&x.target&&x.kind):[];
 webulaGraphSignature='';
 webulaRender(true);
}
function webulaMergeRelationships(nodes,treeLinks){
 if(webulaSource!=='engine')return {nodes,links:treeLinks};
 const ids=new Set(nodes.map(x=>x.id));
 const usedExternalIds=new Set(webulaDependencyLinks.filter(e=>webulaKinds[e.kind] &&
   typeof e.target==='string' && e.target.startsWith('ext:')).map(e=>e.target));
 for(const n of webulaExternalNodes){
   if(!usedExternalIds.has(n.id))continue;
   if(!ids.has(n.id)){
     ids.add(n.id);
     nodes.push({...n, val:3});
   }
 }
 const links=treeLinks.filter(x=>webulaKinds.tree);
 const extras=[...webulaDependencyLinks,...webulaManualLinks];
 for(const x of extras){
   if(!webulaKinds[x.kind])continue;
   if(!ids.has(x.source)||!ids.has(x.target))continue;
   links.push({...x});
 }
 return {nodes,links};
}
function webulaSelectNode(node,event){
 webulaSelectedNode=node;
 webulaSelectedLink=null;
 $('wb-link-delete').hidden=true;
 $('wb-open-selected').hidden=node.type!=='code'&&node.type!=='file'&&node.type!=='config'&&node.type!=='doc';
 $('wb-rel-selected').textContent=node.path||node.id;
 const info=webulaDependencyMap[node.path];
 const detail=info?('Imports: '+(info.internal||[]).length+' internal, '+
    (info.external||[]).length+' external, '+(info.unresolved||[]).length+' unresolved') :
    (node.type==='external'?'External dependency':'Select Bind to create a relationship');
 webulaShowDetail(node.name,webulaNodeTooltip(node)+' · '+detail);
 if(webulaPendingBindSource){
   if(node.id!==webulaPendingBindSource){
      const kind=$('wb-link-kind').value;
      const data={source:webulaPendingBindSource,target:node.id,kind};
      if(!webulaManualLinks.some(x=>x.source===data.source&&x.target===data.target&&x.kind===kind)){
        webulaManualLinks.push(data);
        webulaSaveBindings();
      }
      webulaPendingBindSource=null;
      $('wb-rel-selected').textContent='Linked: '+data.source+' → '+data.target;
   }else{
      $('wb-rel-selected').textContent='Pick a different target node';
   }
   return;
 }
   // Inspect on single click; open file on double click or with the button.
 if(webulaPulseArmed)webulaTraceFrom(node);
 if(event&&event.detail>=2)webulaOpenSelectedFile();
}
function webulaOpenSelectedFile(){
 if(!webulaSelectedNode || !webulaSelectedNode.id.startsWith('file:'))return;
 webulaOpenFile(webulaSelectedNode.path);
}
function webulaBeginBind(){
 if(!webulaSelectedNode){
   $('wb-rel-selected').textContent='Select a source node in the graph first';
   return;
 }
 webulaPendingBindSource=webulaSelectedNode.id;
 $('wb-rel-selected').textContent='Source pinned: '+webulaSelectedNode.name+' · click a target node';
}
function webulaSaveBindings(){
 if(webulaSource!=='engine')return;
 send({type:'builder_cmd',cmd:'webula_save_links',links:webulaManualLinks});
 webulaGraphSignature='';
 webulaRender(true);
}
function webulaInspectLink(link){
 webulaSelectedLink=link;
 webulaSelectedNode=null;
 $('wb-open-selected').hidden=true;
 $('wb-rel-selected').textContent=webulaLinkLabel(link);
 const src=typeof link.source==='object'?link.source.id:link.source;
 const dst=typeof link.target==='object'?link.target.id:link.target;
 webulaShowDetail('RELATIONSHIP: '+String(link.kind).toUpperCase(),src+' → '+dst+
   (link.spec?' · declared as '+link.spec:''));
 if(webulaPulseArmed)webulaTraceFrom({id:src});
 $('wb-link-delete').hidden=!['binds','feeds','related','calls','manual_dep'].includes(link.kind);
}
function webulaRemoveSelectedLink(){
 const selected=webulaSelectedLink;
 if(!selected)return;
 const src=typeof selected.source==='object'?selected.source.id:selected.source;
 const dst=typeof selected.target==='object'?selected.target.id:selected.target;
 const length=webulaManualLinks.length;
 webulaManualLinks=webulaManualLinks.filter(x=>!(x.source===src&&x.target===dst&&x.kind===selected.kind));
 if(webulaManualLinks.length!==length){
   webulaSelectedLink=null;
   $('wb-link-delete').hidden=true;
   webulaSaveBindings();
   webulaShowDetail('Link removed','Manual relationship deleted and saved');
 }
}

/* WEBULA FLOATING GRAPH, PANEL CONTROLS AND TRACE PULSE V2 */
let webulaInspectorDismissed=false;
let webulaPulseArmed=false;
let webulaPulseRun=0;
let webulaPulseTimers=[];
let webulaLastTrace={start:null,nodes:0,edges:0,levels:0};
function webulaToggleInspector(force){
 const p=$('webula-graph-inspector');
 const visible=typeof force==='boolean'?force:p.hidden;
 p.hidden=!visible;
 webulaInspectorDismissed=!visible;
 const button=$('wb-inspect-toggle');
 if(button)button.setAttribute('aria-expanded',String(visible));
 return visible;
}
function webulaCloseAllPanels(){
 webulaToggleVisuals(false);
 webulaToggleRelations(false);
 webulaToggleInspector(false);
}
function webulaTraceMessage(msg){
 const el=$('wb-trace-info');
 if(el){el.textContent=msg;el.title=msg;}
}
function webulaTraceCancel(){
 webulaPulseRun++;
 for(const handle of webulaPulseTimers)clearTimeout(handle);
 webulaPulseTimers=[];
 webulaTraceNodes.clear();webulaTraceEdges.clear();
 webulaTraceHighlight();
}
function webulaTogglePulse(force){
 webulaPulseArmed=typeof force==='boolean'?force:!webulaPulseArmed;
 const b=$('wb-pulse-btn');
 if(b){
  b.setAttribute('aria-pressed',String(webulaPulseArmed));
  b.textContent=webulaPulseArmed?'◉ PULSE ON':'◎ TRACE PULSE';
 }
 if(!webulaPulseArmed){
  webulaTraceCancel();
  webulaTraceMessage('Pulse off · choose relation filters to show connections');
 }else{
  webulaTraceMessage('Pulse on · select a node to trace its visible relationships');
  if(webulaSelectedNode)webulaTraceFrom(webulaSelectedNode);
 }
}
function webulaTraceFrom(start){
 if(!webulaPulseArmed || !webulaGraph || !start)return;
 const graph=webulaGraph.graphData();
 const lines=graph.links||[];
 if(!lines.length){
  webulaTraceMessage('All links hidden · check a relationship type to trace');
  return;
 }
 webulaTraceCancel();
 const run=webulaPulseRun;
 // BFS across EVERY connected node and EVERY visible relation.
 // No arbitrary depth or edge limit: only filtered-out edges are excluded.
 const adj=new Map();
 const idOf=node=>typeof node==='object'?node?.id:node;
 for(const edge of lines){
  const a=idOf(edge.source),b=idOf(edge.target);
  if(!a||!b)continue;
  if(!adj.has(a))adj.set(a,[]);
  if(!adj.has(b))adj.set(b,[]);
  adj.get(a).push({to:b,edge});
  adj.get(b).push({to:a,edge});
 }
 const source=idOf(start);
 const queue=[{node:source,level:0}];
 const visited=new Set([source]),visitedEdges=new Set();
 const waves=[];
 for(let q=0;q<queue.length;q++){
  const {node,level}=queue[q];
  for(const {to,edge} of adj.get(node)||[]){
   if(!visitedEdges.has(edge)){
    visitedEdges.add(edge);
    if(!waves[level])waves[level]=[];
    waves[level].push(edge);
   }
   if(!visited.has(to)){
    visited.add(to);
    queue.push({node:to,level:level+1});
   }
  }
 }
 webulaTraceNodes=visited;
 webulaTraceEdges=visitedEdges;
 webulaTraceHighlight();
 webulaLastTrace={start:source,nodes:visited.size,edges:visitedEdges.size,levels:waves.length};
 webulaTraceMessage('Tracing '+visited.size+' nodes / '+visitedEdges.size+' visible links · '+waves.length+' hops');
 // Emit a true Three.js particle down each selected graph edge in waves.
 // Edges are kept visually unchanged. Only transient highlights are emitted.
 webulaGraph.linkDirectionalParticleColor(edge=>{
  const rgb=webulaKindColors[edge.kind]||webulaKindColors.tree;
  return '#'+rgb.map(v=>Number(v).toString(16).padStart(2,'0')).join('');
 });
 webulaGraph.linkDirectionalParticleWidth(4.5);
 webulaGraph.linkDirectionalParticleSpeed(.012);
 waves.forEach((edges,index)=>{
  const h=setTimeout(()=>{
   if(run!==webulaPulseRun || !webulaGraph)return;
   for(const edge of edges){
    try{webulaGraph.emitParticle(edge);}
    catch(err){console.warn('Webula trace pulse:',err);break;}
   }
  },index*200);
  webulaPulseTimers.push(h);
 });
}

/* Webula Explorer controller: shared native JL tree and browser-mounted folder graph. */
let webulaSource='engine';
let webulaActiveMode='project';
let webulaProjectName='My First Project';
function webulaProjectState(d){
  webulaActiveMode=d.engine_mode?'engine':'project';
  if(d.selected) webulaProjectName=d.selected;
  const select=$('webula-project-select');
  select.replaceChildren();
  (d.projects||[]).forEach(name=>{
    const option=document.createElement('option');
    option.value=name;option.textContent=name;select.appendChild(option);
  });
  select.value=webulaProjectName;
  webulaSource='engine';
  webulaRefreshLabel();
}
function webulaNewProject(){
  const name=prompt('New project name:');
  if(name&&name.trim())send({type:'builder_cmd',cmd:'project_create',name:name.trim()});
}
function webulaSelectProject(name){
  if(name)send({type:'builder_cmd',cmd:'project_select',name});
}
function webulaBackToProject(){
  send({type:'builder_cmd',cmd:'project_select',name:webulaProjectName});
}
let webulaFiles=[];
let webulaFileSizes=new Map(); // File path -> actual byte size
let webulaMounted=new Map();
let webulaMountName='';
let webulaGraph=null;
let webulaGraphSignature='';
let webulaCurrentGraph={nodes:[],links:[]};
const webulaColors={folder:'#55d4ec',code:'#57ebc6',config:'#efae72',doc:'#aa8bfa',image:'#ed68c5',external:'#aa7dfb',file:'#93aed8'};
function webulaReceiveTree(files,fileSizes={}){
  webulaFiles=Array.isArray(files)?files.filter(x=>typeof x==='string'):[];
  // A size of 0 is meaningful; missing and inaccessible sizes stay unknown.
  webulaFileSizes=new Map(Object.entries(fileSizes||{}).filter(([path,bytes])=>
    Number.isFinite(bytes)&&bytes>=0));
  if(webulaSource==='engine'){
    webulaRefreshLabel();
    webulaRender(true);
    // Analyze live project code whenever the file tree is updated.
    setTimeout(webulaRequestRelations,150);
  }
}
function webulaRefreshLabel(){
  const isEngine=webulaSource==='engine';
  const files=isEngine?webulaFiles:Array.from(webulaMounted.keys());
  $('webula-folder-label').firstChild.textContent=isEngine?(webulaActiveMode==='engine'?'ENGINE INTERNALS ':'PROJECT / '+webulaProjectName+' '):'FOLDER / '+webulaMountName+' ';
  $('webula-count').textContent=files.length+' files';
  $('webula-source-hint').textContent=isEngine?(webulaActiveMode==='engine'?'Engine source: read-only. Select your project to edit.':'Active project: '+webulaProjectName+'. SparkByte file tools use this folder.'):'Browser mounted folder (read-only). Select a node to preview it.';
  $('webula-engine-btn').textContent=webulaActiveMode==='engine'?'BACK TO PROJECT':'ENGINE FILES';
  $('webula-engine-btn').onclick=webulaActiveMode==='engine'?webulaBackToProject:webulaUseEngine;
  $('webula-engine-btn').style.borderColor=webulaActiveMode==='engine'?'#61e9f5':'#365571';
  $('webula-mount-btn').style.borderColor=isEngine?'#365571':'#61e9f5';
  for(const b of $('sidebar-header').querySelectorAll('.sb-actions button')){
    if(b.title==='New File'||b.title==='New Folder'){const allowed=isEngine&&webulaActiveMode==='project';b.disabled=!allowed;b.style.opacity=allowed?'1':'.3';}
  }
}
function webulaUseEngine(){
  webulaSource='engine';
  send({type:'builder_cmd',cmd:'project_engine'});
}
function webulaMount(){
  const picker=$('webula-folder-picker');
  picker.value='';
  picker.click();
}
function webulaFolderPicked(e){
  const files=Array.from(e.target.files||[]);
  if(!files.length)return;
  webulaMounted.clear();
  files.forEach(f=>{if(f.webkitRelativePath)webulaMounted.set(f.webkitRelativePath.replace(/\\/g,'/'),f);});
  if(!webulaMounted.size)return;
  webulaMountName=webulaMounted.keys().next().value.split('/')[0];
  webulaSource='local';
  webulaRefreshLabel();
  renderTree(Array.from(webulaMounted.keys()));
  // Disable the SparkByte delete/rename context menu for browser-mounted files.
  document.querySelectorAll('#sidebar .tree-item,#sidebar .tree-dir').forEach(el=>{
    el.oncontextmenu=ev=>ev.preventDefault();
  });
  switchCenterTab('webula');
  webulaRender(true);
}
function webulaShowDetail(name,meta,preview){
  if(!webulaInspectorDismissed)webulaToggleInspector(true);
  $('webula-selection').textContent=name;
  $('webula-selection-meta').textContent=meta;
  const p=$('webula-selection-preview');
  p.textContent=(preview||'').slice(0,2000);
  p.style.display=preview?'block':'none';
}
async function webulaOpenFile(path){
  if(webulaSource==='engine'){openFile(path);return;}
  const f=webulaMounted.get(path);
  if(!f)return;
  switchCenterTab('webula');
  if(f.size>512000){webulaShowDetail(f.name,'Local read-only file exceeds the 512 KB preview limit');return;}
  if(!/\.(jl|py|ts|tsx|js|jsx|md|json|toml|txt|html|css|yml|yaml|svg|sh|ps1|sql|java|rs|go)$/i.test(f.name)){
    webulaShowDetail(f.name,'Local read-only file · binary preview unavailable');return;
  }
  try{webulaShowDetail(f.name,path+' · browser-mounted · read only',await f.text());}
  catch(error){webulaShowDetail(f.name,'Preview error: '+String(error).slice(0,140));}
}
// WEBULA FILE SIZE SCALING V1
// Logarithmic scaling lets a 1KB source and a 10MB asset both remain visible,
// without the larger node hiding its neighbors.
function webulaNodeFileSize(path){
  if(webulaSource==='engine')return webulaFileSizes.get(path);
  return webulaMounted.get(path)?.size;
}
function webulaFormatFileSize(bytes){
  if(!Number.isFinite(bytes)||bytes<0)return 'Size unavailable';
  if(bytes<1024)return bytes+' B';
  const units=['KB','MB','GB','TB'];
  let size=bytes,unit=-1;
  do{size/=1024;unit++;}while(size>=1024&&unit<units.length-1);
  return (size<10?size.toFixed(1):Math.round(size))+' '+units[unit];
}
function webulaNodeTooltip(node){
  const size=Number.isFinite(node.sizeBytes)
    ?' · '+webulaFormatFileSize(node.sizeBytes):'';
  return (node.path||node.name)+size;
}
function webulaType(path,isFolder){
  if(isFolder)return 'folder';
  if(/\.(json|toml|yaml|yml|ini|env)$/i.test(path))return 'config';
  if(/\.(md|txt|rst)$/i.test(path))return 'doc';
  if(/\.(png|jpg|jpeg|gif|webp|svg)$/i.test(path))return 'image';
  if(/\.(jl|py|ts|tsx|js|jsx|rs|go|java|sh|ps1|sql|c|cpp)$/i.test(path))return 'code';
  return 'file';
}
function webulaBuildGraph(files){
  const root=webulaSource==='engine'?'JL Engine':webulaMountName;
  const nodes=new Map();
  const links=[];
  nodes.set('dir:',{id:'dir:',name:root,type:'folder',val:16,path:''});
  const validSizes=files.map(webulaNodeFileSize).filter(x=>Number.isFinite(x)&&x>=0);
  const maxBytes=validSizes.length?Math.max(...validSizes):0;
  // WEBULA COMPLETE GRAPH 20261018: iterate every file, no arbitrary 400 cap.
  for(const filepath of files){
    const parts=filepath.split('/').filter(Boolean);
    for(let i=0;i<parts.length && (webulaVisual.maxDepth===0||i<webulaVisual.maxDepth);i++){
      const path=parts.slice(0,i+1).join('/');
      const last=i===parts.length-1;
      const id=(last?'file:':'dir:')+path;
      if(nodes.has(id))continue;
      const parent=i===0?'':parts.slice(0,i).join('/');
      const type=webulaType(path,!last);
      if(last){
        const sizeBytes=webulaNodeFileSize(path);
        const measured=Number.isFinite(sizeBytes)&&sizeBytes>=0;
        const sizeScale=measured&&maxBytes>0
          ?Math.min(1,Math.log1p(sizeBytes)/Math.log1p(maxBytes)):0;
        // val remains useful for graph library mechanics; visible mesh uses sizeScale.
        nodes.set(id,{id,name:parts[i],path,type,val:2+sizeScale*16,
          sizeBytes:measured?sizeBytes:null,sizeScale,hasFileSize:measured});
      }else{
        nodes.set(id,{id,name:parts[i],path,type,val:8});
      }
      links.push({source:'dir:'+parent,target:id,kind:'tree'});
    }
  }
  return webulaMergeRelationships(Array.from(nodes.values()),links);
}

// Open the real Webula application in full-screen workspace mode.
// The native integrated file graph remains available when this portal is closed.
// Cross-origin Webula state is kept alive while hidden, but its data is not
// silently synced to the JL Engine project. Mount/select folders there separately.
let _wbOriginalLoaded=false;
function webulaOpenOriginal(){
 const area=$('wb-original-app'),frame=$('wb-original-frame');
 if(!area||!frame)return;
 if(!_wbOriginalLoaded){
   frame.src='https://www.webulacode.com/';
   _wbOriginalLoaded=true;
 }
 area.hidden=false;
 document.body.classList.add('wb-original-open');
 $('wb-original-top').setAttribute('aria-pressed','true');
}
function webulaCloseOriginal(){
 const area=$('wb-original-app');
 if(area)area.hidden=true;
 document.body.classList.remove('wb-original-open');
 $('wb-original-top').setAttribute('aria-pressed','false');
 if(_currentCenterTab==='webula')requestAnimationFrame(webulaRender);
}
document.addEventListener('keydown',e=>{
 if(e.key==='Escape' && document.body.classList.contains('wb-original-open')){
   webulaCloseOriginal();
 }
});

/* WEBULA VISUAL CONTROLS V1: native SparkByte graph restoration */
const webulaVisualDefaults=Object.freeze({
  nodeGlow:.72,nodeSize:4,linkOpacity:.65,linkWidth:1.3,maxDepth:0,charge:-90,
  starfieldEnabled:true,starCount:2000,starSpread:1500,starOpacity:.62,
  starSize:.8,autoRotate:true,rotate:.25,showLabels:true,linkParticles:false
});
let webulaVisual={...webulaVisualDefaults};
try{
 const saved=JSON.parse(localStorage.getItem('sb_webula_visuals_v1')||'null');
 if(saved&&typeof saved==='object'){
  for(const k of Object.keys(webulaVisualDefaults)){
   const v=saved[k],expected=webulaVisualDefaults[k];
   if(typeof v===typeof expected && (typeof v==='boolean'||Number.isFinite(v)))webulaVisual[k]=v;
  }
 }
}catch(err){console.warn('Webula settings reset:',err);}
let webulaStarCloud=null,webulaGlowTexture=null;
function webulaToggleVisuals(force){
 const panel=$('wb-visual-panel');
 const open=typeof force==='boolean'?force:panel.hidden;
 panel.hidden=!open;
 $('wb-visuals-toggle').setAttribute('aria-expanded',String(open));
 if(open)webulaSyncVisualControls();
}
function webulaResetVisuals(){webulaVisual={...webulaVisualDefaults};webulaVisualChanged('reset');}
function webulaSyncVisualControls(){
 document.querySelectorAll('#wb-visual-panel [data-wb-setting]').forEach(el=>{
  const k=el.dataset.wbSetting;
  if(el.type==='checkbox')el.checked=Boolean(webulaVisual[k]);
  else el.value=String(webulaVisual[k]);
  const output=$('wb-v-'+k);
  if(output)output.textContent=k==='maxDepth'&&webulaVisual[k]===0?'ALL':
    (Number.isInteger(webulaVisual[k])?String(webulaVisual[k]):Number(webulaVisual[k]).toFixed(2));
 });
}
function webulaVisualChanged(key){
 localStorage.setItem('sb_webula_visuals_v1',JSON.stringify(webulaVisual));
 webulaSyncVisualControls();
 if(key==='maxDepth'||key==='reset'){
  webulaGraphSignature='';
  webulaRender(true);
 }
 webulaApplyVisuals(key);
}
document.querySelectorAll('#wb-visual-panel [data-wb-setting]').forEach(el=>{
 const k=el.dataset.wbSetting;
 el.addEventListener('input',()=>{
  webulaVisual[k]=el.type==='checkbox'?el.checked:Number(el.value);
  webulaVisualChanged(k);
 });
});
function webulaGlowMap(){
 if(webulaGlowTexture||typeof THREE==='undefined')return webulaGlowTexture;
 const canvas=document.createElement('canvas');canvas.width=128;canvas.height=128;
 const ctx=canvas.getContext('2d');
 const gradient=ctx.createRadialGradient(64,64,0,64,64,64);
 gradient.addColorStop(0,'rgba(255,255,255,.95)');
 gradient.addColorStop(.15,'rgba(255,255,255,.65)');
 gradient.addColorStop(.5,'rgba(255,255,255,.18)');
 gradient.addColorStop(1,'rgba(255,255,255,0)');
 ctx.fillStyle=gradient;ctx.fillRect(0,0,128,128);
 webulaGlowTexture=new THREE.CanvasTexture(canvas);
 return webulaGlowTexture;
}
function webulaNodeObject(node){
 const highlighted=webulaPulseArmed&&webulaTraceNodes.has(node.id);
 const color=highlighted?'#fff6c4':(webulaColors[node.type]||webulaColors.file);
 const radius=Math.max(1,webulaVisual.nodeSize)*(highlighted?1.35:1)*
   (node.hasFileSize ? (.45+1.65*node.sizeScale) :
    node.type==='folder' ? 1 : Math.max(.55,Math.min(1.4,(node.val||4)/8)));
 const group=new THREE.Group();
 const core=new THREE.Mesh(
   new THREE.SphereGeometry(radius,12,10),
   new THREE.MeshPhongMaterial({color,emissive:color,emissiveIntensity:highlighted?1.3:.45,shininess:85})
 );
 group.add(core);
 if(webulaVisual.nodeGlow>0.02){
   const mat=new THREE.SpriteMaterial({
     map:webulaGlowMap(),color,transparent:true,opacity:highlighted?1:Math.min(.9,webulaVisual.nodeGlow*.42),
     blending:THREE.AdditiveBlending,depthWrite:false
   });
   const glow=new THREE.Sprite(mat);
   const extent=radius*(2.1+webulaVisual.nodeGlow*1.3);
   glow.scale.set(extent,extent,1);
   group.add(glow);
 }
 return group;
}
function webulaRefreshStars(key){
 if(!webulaGraph||typeof THREE==='undefined')return;
 const scene=webulaGraph.scene();
 if(!webulaVisual.starfieldEnabled || webulaVisual.starCount<=0){
   if(webulaStarCloud){
     scene.remove(webulaStarCloud);
     webulaStarCloud.geometry.dispose();webulaStarCloud.material.dispose();
     webulaStarCloud=null;
   }
   return;
 }
 const recreate=!webulaStarCloud||['starCount','starSpread','reset'].includes(key);
 if(recreate){
   if(webulaStarCloud){
     scene.remove(webulaStarCloud);
     webulaStarCloud.geometry.dispose();webulaStarCloud.material.dispose();
   }
   const count=Math.min(12000,Math.max(0,Math.floor(webulaVisual.starCount)));
   const values=new Float32Array(count*3);
   for(let i=0;i<count;i++){
     values[i*3]=(Math.random()-.5)*webulaVisual.starSpread;
     values[i*3+1]=(Math.random()-.5)*webulaVisual.starSpread;
     values[i*3+2]=(Math.random()-.5)*webulaVisual.starSpread;
   }
   const geo=new THREE.BufferGeometry();
   geo.setAttribute('position',new THREE.BufferAttribute(values,3));
   webulaStarCloud=new THREE.Points(geo,
     new THREE.PointsMaterial({color:'#bbdcff',size:webulaVisual.starSize,
       sizeAttenuation:true,opacity:webulaVisual.starOpacity,transparent:true,depthWrite:false}));
   webulaStarCloud.name='webula-starry-night';
   webulaStarCloud.frustumCulled=false;
   scene.add(webulaStarCloud);
 }else{
   webulaStarCloud.material.opacity=webulaVisual.starOpacity;
   webulaStarCloud.material.size=webulaVisual.starSize;
   webulaStarCloud.material.needsUpdate=true;
 }
}
function webulaApplyVisuals(key){
 if(!webulaGraph)return;
 if(typeof THREE!=='undefined'){
   if(['reset','nodeGlow','nodeSize','init'].includes(key)){
     webulaGraph.nodeThreeObject(n=>webulaNodeObject(n));
     webulaGraph.nodeThreeObjectExtend(false);
   }
   if(['reset','starCount','starSpread','starOpacity','starSize','starfieldEnabled','init'].includes(key))
     webulaRefreshStars(key);
 }
 if(['reset','linkOpacity','linkWidth','init'].includes(key)){
   webulaGraph.linkColor(webulaLinkColor);
   webulaGraph.linkWidth(webulaLinkWidth);
 }
 if(['reset','showLabels','init'].includes(key))
   webulaGraph.nodeLabel(n=>webulaVisual.showLabels?webulaNodeTooltip(n):'');
 if(['reset','linkParticles','init'].includes(key)){
   webulaGraph.linkDirectionalParticles(webulaVisual.linkParticles?2:0);
   webulaGraph.linkDirectionalParticleWidth(webulaPulseArmed?4.5:1);
   webulaGraph.linkDirectionalParticleSpeed(webulaPulseArmed?.016:.004);
 }
 if(['reset','autoRotate','rotate','init'].includes(key)){
   webulaGraph.controls().autoRotate=webulaVisual.autoRotate;
   webulaGraph.controls().autoRotateSpeed=webulaVisual.rotate;
 }
 if(['reset','charge','init'].includes(key)){
   const charge=webulaGraph.d3Force('charge');
   if(charge&&typeof charge.strength==='function')charge.strength(webulaVisual.charge);
   webulaGraph.d3ReheatSimulation();
 }
}

function webulaRender(force=false){
  const el=$('webula-graph-stage');
  if(!el)return;
  const files=webulaSource==='engine'?webulaFiles:Array.from(webulaMounted.keys());
  const sig=webulaSource+'-'+files.length+'-'+(files[0]||'')+'-'+(files[files.length-1]||'');
  if(sig!==webulaGraphSignature||force){
    webulaCurrentGraph=webulaBuildGraph(files);
    webulaGraphSignature=sig;
    const graphFileCount=webulaCurrentGraph.nodes.filter(n=>n.id.startsWith('file:')).length;
    const allDependencyCount=webulaDependencyLinks.length;
    const shownDeps=webulaCurrentGraph.links.filter(e=>e.kind!=='tree' &&
      !['binds','feeds','related','calls','manual_dep'].includes(e.kind)).length;
    const manualShown=webulaCurrentGraph.links.filter(e=>['binds','feeds','related','calls','manual_dep'].includes(e.kind)).length;
    const countEl=$('webula-graph-stats');
    countEl.textContent=graphFileCount+'/'+files.length+' files · '+
      shownDeps+'/'+allDependencyCount+' parsed links · '+manualShown+' bindings · '+
      webulaCurrentGraph.nodes.length+' nodes · '+webulaCurrentGraph.links.length+' total links';
    countEl.title='All indexed file nodes are shown unless you explicitly reduce Graph Depth. Dependency filters can hide relationship types. Every hidden relationship appears in the parsed-vs-shown count.';
    countEl.style.color=graphFileCount===files.length&&shownDeps===allDependencyCount?'#91f1bd':'#e4cb77';
    $('webula-graph-empty').style.display=files.length?'none':'block';
  }
  if(_currentCenterTab!=='webula')return;
  if(typeof ForceGraph3D!=='function'){
    $('webula-graph-empty').textContent='3D graph library did not load, but the file tree is usable.';
    $('webula-graph-empty').style.display='block';return;
  }
  try{
    if(!webulaGraph){
      webulaGraph=ForceGraph3D()(el)
        .backgroundColor('#030814')
        .nodeLabel(webulaNodeTooltip)
        .nodeColor(n=>webulaColors[n.type]||webulaColors.file)
        .nodeRelSize(4).linkWidth(webulaLinkWidth)
        .linkColor(webulaLinkColor)
        .linkLabel(webulaLinkLabel)
        .onNodeClick((n,event)=>webulaSelectNode(n,event))
        .onNodeRightClick(n=>{webulaSelectNode(n);webulaOpenSelectedFile();})
        .onLinkClick(webulaInspectLink);
    }
    if(el.clientWidth&&el.clientHeight){
      webulaGraph.width(el.clientWidth).height(el.clientHeight);
      if(!webulaGraph.__wbConfigured){webulaGraph.__wbConfigured=true;webulaApplyVisuals('init');}
      if(force||webulaGraph.graphData().nodes.length!==webulaCurrentGraph.nodes.length){
        webulaGraph.graphData(webulaCurrentGraph);
      }
    }
  }catch(e){console.warn('Webula graph:',e);$('webula-graph-empty').textContent='Graph failed, file browser still available.';$('webula-graph-empty').style.display='block';}
}
function webulaFit(){if(webulaGraph)webulaGraph.zoomToFit(650,60);}
function webulaReheat(){if(webulaGraph)webulaGraph.d3ReheatSimulation();}
window.addEventListener('resize',()=>{
 if(_currentCenterTab==='webula'&&webulaGraph){
   const el=$('webula-graph-stage');webulaGraph.width(el.clientWidth).height(el.clientHeight);
 }
});

/* ====== FILE TREE ====== */
function loadFileTree(){send({type:'builder_cmd',cmd:'project_list'});send({type:'builder_cmd',cmd:'list_tree'});}
function loadAgents(){send({type:'builder_cmd',cmd:'list_agents'});}

function renderTree(files){
  const exts=['.jl','.json','.toml','.py','.md','.txt','.html','.css','.js','.jsx','.ts','.tsx','.vue','.sql','.rs','.go','.sh','.ps1','.bat','.svg','.yaml','.yml','.env','.gitignore'];
  const tree={};
  files.forEach(f=>{
    const parts=f.split('/');
    let node=tree;
    for(let i=0;i<parts.length-1;i++){
      if(!node[parts[i]])node[parts[i]]={};
      node=node[parts[i]];
    }
    const name=parts[parts.length-1];
    const ext=name.includes('.')?'.'+name.split('.').pop():'';
    if(exts.includes(ext)||name==='.gitignore'||name==='.env')node[name]=f;
  });
  function renderNode(obj,prefix){
    let html='';
    const dirs=[],fils=[];
    Object.keys(obj).sort().forEach(k=>{typeof obj[k]==='string'?fils.push(k):dirs.push(k);});
    dirs.forEach(d=>{
      const full=prefix?prefix+'/'+d:d;
      const open=!collapsedDirs.has(full);
      html+='<div class="tree-dir" onclick="toggleDir(event,\''+full.replace(/'/g,"\\'")+'\')"><span class="arrow '+(open?'open':'')+'">▶</span> '+d+'</div>';
      if(open)html+='<div class="tree-dir-children">'+renderNode(obj[d],full)+'</div>';
    });
    fils.forEach(f=>{
      const path=obj[f];
      const icon=f.endsWith('.jl')?'◈':f.endsWith('.json')?'{}':f.endsWith('.py')?'🐍':'·';
      const cls=activeTab>=0&&tabs[activeTab].path===path?'active':'';
      const dirty=tabs.find(t=>t.path===path&&t.dirty)?'dirty':'';
      html+='<div class="tree-item '+cls+' '+dirty+'" data-path="'+path+'" onclick="webulaOpenFile(\''+path.replace(/'/g,"\\'")+'\')">'+icon+' '+f+'</div>';
    });
    return html;
  }
  $('tree-content').innerHTML=renderNode(tree,'')||'<div style="color:var(--dim);padding:10px;">empty</div>';
  // attach context menu
  document.querySelectorAll('.tree-item,.tree-dir').forEach(el=>{
    el.oncontextmenu=ev=>{ev.preventDefault();showCtxMenu(ev,el.dataset.path||el.textContent.trim());};
  });
}

function toggleDir(ev,dir){
  ev.stopPropagation();
  collapsedDirs.has(dir)?collapsedDirs.delete(dir):collapsedDirs.add(dir);
  loadFileTree();
}

/* ====== TABS ====== */
function openFile(path){
  const idx=tabs.findIndex(t=>t.path===path);
  if(idx>=0){activateTab(idx);return;}
  tabs.push({path,content:'',dirty:false});
  activateTab(tabs.length-1);
  send({type:'builder_cmd',cmd:'read_file',path});
}

function onFileLoaded(content){
  if(activeTab<0)return;
  tabs[activeTab].content=content;
  tabs[activeTab].dirty=false;
  codeEditor.value=content;
  editorEmpty.style.display='none';
  renderTabs();
  updateStatus();
}

const VIEW_STATE_KEY = 'sb_view_state';

const DEFAULT_VIEW_STATE = {
  version: 1,
  active_center_tab: 'editor',
  open_file_paths: [],
  active_file_idx: -1,
  sidebar_visible: false,
  chat_collapsed: false,
  sidebar_width_px: 220,
  chat_width_px: 340,
  terminal_height_px: 200,
  split_mode: 'single',
  browser_last_url: 'https://duckduckgo.com',
  mission_visual_mode: false
};

let currentViewState = Object.assign({}, DEFAULT_VIEW_STATE);

function loadViewState() {
  try {
    const raw = localStorage.getItem(VIEW_STATE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw);
      if (parsed && parsed.version === 1) {
        currentViewState = Object.assign({}, DEFAULT_VIEW_STATE, parsed);
      }
    }
  } catch (e) {
    console.warn('Failed to load view state from localStorage', e);
  }
}

function saveViewState() {
  try {
    localStorage.setItem(VIEW_STATE_KEY, JSON.stringify(currentViewState));
  } catch (e) {
    console.warn('Failed to persist view state', e);
  }
}

function applyRestoredViewState() {
  const sb = $('sidebar');
  if (sb) {
    if (currentViewState.sidebar_width_px) sb.style.width = currentViewState.sidebar_width_px + 'px';
    if (currentViewState.sidebar_visible) sb.classList.remove('hidden');
    else sb.classList.add('hidden');
  }

  const cp = $('chat-panel');
  if (cp) {
    if (currentViewState.chat_width_px) cp.style.width = currentViewState.chat_width_px + 'px';
    if (currentViewState.chat_collapsed) {
      cp.classList.add('collapsed');
      const ct = $('chat-toggle'); if (ct) ct.textContent = '▶';
      const cb = $('chat-body'); if (cb) cb.style.display = 'none';
    }
  }

  const tw = $('terminal-wrap');
  if (tw && currentViewState.terminal_height_px) tw.style.height = currentViewState.terminal_height_px + 'px';

  const mvm = $('mission-visual-mode');
  if (mvm) mvm.checked = !!currentViewState.mission_visual_mode;

  switchCenterTab(currentViewState.active_center_tab || 'editor', false);
}

let _currentCenterTab = 'editor';
let forgeTabActive = false;
let _forgeCurrentName = '';
let _forgeStreaming = false;
let _mindActive = false;
let _mindHasData = false;
let _missionActive = false;
let _missionRunning = false;
let _missionRequestId = 0;
let _browserActive = false;
let _termActive = false;

function switchCenterTab(tabName, persist = true) {
  // Opening a file or another tool automatically restores the normal panels.
  if(_webulaFullView && tabName !== 'webula')exitWebulaFullView(false);
  _currentCenterTab = tabName;
  if (persist) {
    currentViewState.active_center_tab = tabName;
    saveViewState();
  }

  const panes = [
    'editor-wrap',
    'forge-panel',
    'mind-panel',
    'webula-panel',
    'mission-panel',
    'browser-center',
    'terminal-panel'
  ];
  panes.forEach(id => {
    const el = $(id);
    if (el) {
      el.classList.remove('active');
      if (id === 'editor-wrap' && tabName !== 'editor') el.classList.add('hidden');
    }
  });

  forgeTabActive = false;
  _missionActive = false;
  _mindActive = false;
  _termActive = false;
  _browserActive = false;

  if (tabName === 'editor') {
    const ew = $('editor-wrap');
    if (ew) {
      ew.classList.remove('hidden');
      ew.classList.add('active');
    }
  } else if (tabName === 'forge') {
    forgeTabActive = true;
    const fp = $('forge-panel');
    if (fp) fp.classList.add('active');
  } else if (tabName === 'webula') {
    const el = $('webula-panel');
    if(el)el.classList.add('active');
    requestAnimationFrame(webulaRender);
  } else if (tabName === 'mind') {
    _mindActive = true;
    const mp = $('mind-panel');
    if (mp) mp.classList.add('active');
    if (!window._mindGraph) _mindInit();
    else if (window._mindGraph.width) {
      const c = $('mind-graph-container');
      if (c && c.offsetWidth) window._mindGraph.width(c.offsetWidth).height(c.offsetHeight);
    }
  } else if (tabName === 'mission') {
    _missionActive = true;
    const msp = $('mission-panel');
    if (msp) msp.classList.add('active');
  } else if (tabName === 'browser') {
    _browserActive = true;
    const bp = $('browser-center');
    if (bp) bp.classList.add('active');
  } else if (tabName === 'terminal') {
    _termActive = true;
    const tp = $('terminal-panel');
    if (tp) tp.classList.add('active');
    _xtermInit();
    setTimeout(() => { if (window._xtermFit) window._xtermFit.fit(); if (window._xterm) window._xterm.focus(); }, 50);
  }

  renderTabs();
}


/* WEBULA FULL VIEW V1
   Full workspace mode: no nested iframe, no second browser tab, one-click
   return to original JL panels. Width preferences remain unchanged. */
let _webulaFullView=false;
let _webulaPreviousTab='editor';
function resizeWebulaGraphFrame(){
  if(typeof webulaGraph!=='undefined' && webulaGraph){
    const stage=$('webula-graph-stage');
    if(stage && stage.clientWidth>0 && stage.clientHeight>0){
      webulaGraph.width(stage.clientWidth).height(stage.clientHeight);
    }
  }
}
function exitWebulaFullView(restorePrevious=true){
  if(!_webulaFullView)return;
  _webulaFullView=false;
  document.body.classList.remove('webula-fullview');
  const btn=$('webula-full-btn');
  btn.textContent='🕸 WEBULA FULL';
  btn.setAttribute('aria-pressed','false');
  $('webula-back-btn').style.display='none';
  if(restorePrevious) switchCenterTab(_webulaPreviousTab||'editor',false);
  requestAnimationFrame(resizeWebulaGraphFrame);
}
function toggleWebulaFullView(force){
  const enable=(typeof force==='boolean')?force:!_webulaFullView;
  if(!enable){exitWebulaFullView(true);return;}
  if(_webulaFullView)return;
  if(typeof _focusMode!=='undefined' && _focusMode)toggleFocusMode(false);
  _webulaPreviousTab=_currentCenterTab==='webula'?'editor':_currentCenterTab;
  _webulaFullView=true;
  document.body.classList.add('webula-fullview');
  const btn=$('webula-full-btn');
  btn.textContent='↩ SPARKBYTE';
  btn.setAttribute('aria-pressed','true');
  $('webula-back-btn').style.display='inline-block';
  switchCenterTab('webula',false);
  requestAnimationFrame(()=>{resizeWebulaGraphFrame();setTimeout(resizeWebulaGraphFrame,150);});
}
document.addEventListener('keydown',e=>{
  if((e.altKey&&!e.ctrlKey&&!e.metaKey&&e.key.toLowerCase()==='w')){
    e.preventDefault();toggleWebulaFullView();
  } else if(e.key==='Escape' && _webulaFullView){
    e.preventDefault();exitWebulaFullView(true);
  }
});

function activateTab(idx){
  if(activeTab>=0 && tabs[activeTab])tabs[activeTab].content=codeEditor.value;
  activeTab=idx;
  codeEditor.value=tabs[idx].content;
  editorEmpty.style.display='none';
  hideFileViewer();
  switchCenterTab('editor');
  updateStatus();
  document.querySelectorAll('.tree-item').forEach(el=>{
    el.classList.toggle('active',el.dataset.path===tabs[idx].path);
  });
}

function closeTab(idx,ev){
  if(ev)ev.stopPropagation();
  tabs.splice(idx,1);
  if(tabs.length===0){activeTab=-1;codeEditor.value='';editorEmpty.style.display='block';}
  else{activeTab=Math.min(idx,tabs.length-1);codeEditor.value=tabs[activeTab].content;}
  renderTabs();updateStatus();
  hideFileViewer();
}

function activateForgeTab()    { switchCenterTab('forge'); }
function deactivateForgeTab()  { if (_currentCenterTab === 'forge') switchCenterTab('editor'); }
function activateMindTab()     { switchCenterTab('mind'); }
function activateMissionTab()  { switchCenterTab('mission'); }
function activateBrowserTab()  { switchCenterTab('browser'); }
function activateTerminalTab() { switchCenterTab('terminal'); }

function renderTabs(){
  const filesTab = `<div class="etab ${fileViewerActive?'active':''}" id="files-tab" onclick="activateFilesTab()">📁 Files</div>`;
  const fileTabs = tabs.map((t,i)=>{
    const name=t.path.split('/').pop();
    const cls=(_currentCenterTab==='editor' && i===activeTab?'active':'')+(t.dirty?' dirty':'');
    return '<div class="etab '+cls+'" onclick="activateTab('+i+')"><span class="tab-name">'+name+'</span><span class="tab-close" onclick="closeTab('+i+',event)">×</span></div>';
  }).join('');
  const forgeCls='forge-tab'+(_forgeStreaming?' streaming':'')+(_currentCenterTab==='forge'?' active':'');
  const forgeTab=`<div class="etab ${forgeCls}" onclick="activateForgeTab()"><span class="tab-badge"></span>🛠 FORGE</div>`;
  const mindCls='mind-tab'+(_mindHasData?' live':'')+(_currentCenterTab==='mind'?' active':'');
  const mindTab=`<div class="etab ${mindCls}" onclick="activateMindTab()"><span class="tab-badge"></span>⬡ MIND</div>`;
  const msnCls='mission-tab'+(_missionRunning?' running':'')+(_currentCenterTab==='mission'?' active':'');
  const missionTab=`<div class="etab ${msnCls}" onclick="activateMissionTab()"><span class="tab-badge"></span>🎯 MISSION</div>`;
  const browCls='browser-tab'+(_currentCenterTab==='browser'?' active':'');
  const browserTab=`<div class="etab ${browCls}" onclick="activateBrowserTab()">🌐 BROWSER</div>`;
  const termCls='term-tab'+(_currentCenterTab==='terminal'?' active':'');
  const terminalTab=`<div class="etab ${termCls}" onclick="activateTerminalTab()">⌨ TERMINAL</div>`;

  const webulaTab = '<div class="etab '+(_currentCenterTab==='webula'?'active':'')+'" onclick="switchCenterTab(\'webula\')">🕸 WEBULA</div>';
  tabBar.innerHTML=webulaTab+fileTabs+forgeTab+mindTab+missionTab+browserTab+terminalTab;
}

/* ── Forge stream handlers ── */
function _forgeStart(d){
  _forgeCurrentName = d.name||'?';
  _forgeStreaming = true;
  $('forge-tool-name').textContent = 'tool_'+_forgeCurrentName;
  $('forge-status').textContent = 'Streaming… ('+d.total_lines+' lines)';
  $('forge-line-counter').textContent = '';
  $('forge-stream').innerHTML = '';
  $('forge-editor').value = '';
  $('forge-push-btn').classList.remove('ready');
  $('forge-push-status').textContent = 'Streaming…';
  // Auto-switch to forge tab
  activateForgeTab();
  renderTabs();
}
function _forgeLine(d){
  const stream = $('forge-stream');
  const span = document.createElement('span');
  span.className='fline';
  span.textContent=(d.line_num+': '+d.line+'\n');
  stream.appendChild(span);
  stream.scrollTop = stream.scrollHeight;
  $('forge-line-counter').textContent = d.line_num+'/'+d.total_lines;
  // Mirror into editor (editor shows clean code, no line numbers)
  $('forge-editor').value += d.line+'\n';
}
function _forgeDone(d){
  _forgeStreaming = false;
  $('forge-status').textContent = '✓ Forge complete — '+d.total_lines+' lines. Edit and push back, or leave as-is.';
  $('forge-line-counter').textContent = '';
  $('forge-push-btn').classList.add('ready');
  $('forge-push-status').textContent = 'Ready. Edit the code above, then push to apply.';
  renderTabs();
}
function _forgeResubmitResult(d){
  if(d.result && !d.result.error){
    $('forge-push-status').textContent = '⚡ Pushed! tool_'+d.name+' is live.';
    $('forge-status').textContent = '✓ Re-forged successfully.';
  } else {
    const err = d.result ? d.result.error : 'Unknown error';
    $('forge-push-status').textContent = '❌ '+(err||'Push failed');
  }
}
function forgePush(){
  const code = $('forge-editor').value.trim();
  if(!code||!_forgeCurrentName) return;
  $('forge-push-status').textContent = 'Pushing…';
  $('forge-push-btn').classList.remove('ready');
  send({type:'forge_resubmit', name:_forgeCurrentName, code:code, description:'Edited via forge stream'});
}
function forgeClear(){
  _forgeCurrentName='';_forgeStreaming=false;
  $('forge-tool-name').textContent='— idle —';
  $('forge-status').textContent='Waiting for forge events…';
  $('forge-line-counter').textContent='';
  $('forge-stream').innerHTML='';
  $('forge-editor').value='';
  $('forge-push-btn').classList.remove('ready');
  $('forge-push-status').textContent='Complete the stream before pushing.';
  renderTabs();
}

/* ====== MIND GRAPH CONTROLLER (C-01) ====== */
window._mindGraph = null;
let _mindData = { nodes: [], links: [] };

const MIND_TAXONOMY_COLORS = {
  goal: '#00ffff',
  action: '#00ff99',
  memory: '#9900ff',
  tool: '#ffcc00',
  concept: '#0088ff',
  constraint: '#ff3333',
  hypothesis: '#ff00ff',
  state: '#888888',
  default: '#00ffaa'
};

function _mindInit() {
  const container = $('mind-graph-container');
  if (!container || typeof ForceGraph3D === 'undefined') return;
  try {
    window._mindGraph = ForceGraph3D()(container)
      .backgroundColor('#050510')
      .nodeLabel(node => `${node.name || node.id} [${node.type || 'node'}]`)
      .nodeColor(node => MIND_TAXONOMY_COLORS[node.type] || MIND_TAXONOMY_COLORS.default)
      .nodeRelSize(5)
      .linkColor(() => 'rgba(80,80,180,0.4)')
      .linkWidth(1.5)
      .onNodeClick(node => {
        const detail = $('mind-detail');
        if (!detail) return;
        $('mind-detail-type').textContent = node.type || 'NODE';
        $('mind-detail-title').textContent = node.name || node.id || 'Unnamed Node';
        $('mind-detail-body').textContent = node.detail || node.description || JSON.stringify(node, null, 2);
        detail.style.display = 'block';
        $('mind-back').style.display = 'block';
      });

    if (_mindData.nodes.length > 0) {
      window._mindGraph.graphData(_mindData);
      $('mind-empty').classList.add('hidden');
    }
  } catch (err) {
    console.warn('ForceGraph3D initialization warning:', err);
  }
}

function _mindApplyGraph(d) {
  _mindHasData = true;
  _mindData = {
    nodes: Array.isArray(d.nodes) ? d.nodes : [],
    links: Array.isArray(d.links) ? d.links : []
  };
  const empty = $('mind-empty');
  if (empty) empty.classList.add('hidden');
  const stats = $('mind-stats');
  if (stats) stats.textContent = `${_mindData.nodes.length} nodes · ${_mindData.links.length} links`;
  if (window._mindGraph) {
    window._mindGraph.graphData(_mindData);
  }
  renderTabs();
}

function _mindApplyNodeUpdate(d) {
  _mindHasData = true;
  const n = d.node || d;
  if (!n || !n.id) return;
  const existingIdx = _mindData.nodes.findIndex(x => x.id === n.id);
  if (existingIdx >= 0) {
    _mindData.nodes[existingIdx] = Object.assign({}, _mindData.nodes[existingIdx], n);
  } else {
    _mindData.nodes.push(n);
  }
  if (d.link) {
    _mindData.links.push(d.link);
  }
  const empty = $('mind-empty');
  if (empty) empty.classList.add('hidden');
  const stats = $('mind-stats');
  if (stats) stats.textContent = `${_mindData.nodes.length} nodes · ${_mindData.links.length} links`;
  if (window._mindGraph) {
    window._mindGraph.graphData(_mindData);
  }
  renderTabs();
}

function mindBack() {
  if (window._mindGraph) {
    window._mindGraph.zoomToFit(400);
  }
  $('mind-back').style.display = 'none';
  $('mind-detail').style.display = 'none';
}

/* ====== MISSION CONTROL CONTROLLER (C-02) ====== */
function missionSend() {
  const inp = $('mission-input');
  if (_missionRunning || !inp || !inp.value.trim()) return;
  const goal = inp.value.trim();
  const requestId = ++_missionRequestId;
  inp.value = '';
  _missionRunning = true;
  const st = $('mission-status');
  if (st) {
    st.textContent = 'RUNNING';
    st.className = 'running';
  }
  renderTabs();
  fetch('/control/dispatch', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ task: goal, agent: agentSelect.value || 'SparkByte', timeout_s: 120 })
  }).then(async response => {
    const result = await response.json();
    if (requestId !== _missionRequestId) return;
    const completed = response.ok && result.ok === true && result.status === 'completed';
    _missionDone({
      ok: completed,
      result: result.result,
      error: result.error || result.message || (completed ? '' : `Dispatch failed (HTTP ${response.status}).`)
    });
  }).catch(error => {
    if (requestId !== _missionRequestId) return;
    _missionDone({ ok: false, error: error.message || String(error) });
  });
  termPrint(`Mission dispatched: "${goal}"`, 'info');
}

function missionAbort() {
  ++_missionRequestId;
  _missionRunning = false;
  const st = $('mission-status');
  if (st) {
    st.textContent = 'ABORTED';
    st.className = 'failed';
  }
  fetch('/control/cancel', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ all: true })
  }).catch(error => termPrint(`Cancellation request failed: ${error.message}`, 'error'));
  termPrint('Mission cancellation requested.', 'warn');
  renderTabs();
}

function _missionApplyPlan(d) {
  _missionRunning = true;
  const st = $('mission-status');
  if (st) {
    st.textContent = 'PLANNING';
    st.className = 'running';
  }
  const stepsEl = $('mission-steps');
  if (stepsEl) {
    stepsEl.innerHTML = '';
    const steps = Array.isArray(d.steps) ? d.steps : [];
    steps.forEach((s, idx) => _msnAppendStep(typeof s === 'string' ? s : (s.text || s.title || `Step ${idx+1}`), idx));
  }
  renderTabs();
}

function _msnAppendStep(text, index) {
  const stepsEl = $('mission-steps');
  if (!stepsEl) return;
  const div = document.createElement('div');
  div.className = 'msn-step';
  div.id = `msn-step-${index}`;
  div.innerHTML = `<span class="msn-step-icon">○</span><span class="msn-step-text">${escHtml(text)}</span>`;
  stepsEl.appendChild(div);
  stepsEl.scrollTop = stepsEl.scrollHeight;
}

function _msnUpdateStep(index, status, error) {
  const el = $(`msn-step-${index}`);
  if (!el) return;
  el.className = `msn-step ${status}`;
  const icon = el.querySelector('.msn-step-icon');
  if (icon) {
    if (status === 'done') icon.textContent = '✓';
    else if (status === 'running') icon.textContent = '▶';
    else if (status === 'failed') icon.textContent = '✕';
    else icon.textContent = '○';
  }
  if (error) {
    let errEl = el.querySelector('.msn-step-err');
    if (!errEl) {
      errEl = document.createElement('div');
      errEl.className = 'msn-step-err';
      el.appendChild(errEl);
    }
    errEl.textContent = error;
  }
}

function _missionApplyFrame(d) {
  const screen = $('mission-screen');
  const empty = $('mission-screen-empty');
  const urlBar = $('mission-url-text');
  if (screen && d.image) {
    const src = d.image.startsWith('data:') ? d.image : `data:image/jpeg;base64,${d.image}`;
    screen.src = src;
    screen.classList.add('visible');
    if (empty) empty.style.display = 'none';
  }
  if (urlBar && d.url) urlBar.textContent = d.url;
}

function _missionThought(d) {
  const box = $('mission-thought-box');
  const txt = $('mission-thought-text');
  const content = d.thought || d.text || '';
  if (txt) txt.textContent = content;
  if (box) box.classList.toggle('visible', !!content);
}

function _missionDone(d) {
  _missionRunning = false;
  const success = d.success === true || d.ok === true;
  const st = $('mission-status');
  if (st) {
    st.textContent = success ? 'COMPLETED' : 'FAILED';
    st.className = success ? 'running' : 'failed';
  }
  termPrint(success ? `Mission completed: ${d.result || 'Done.'}` :
    `Mission failed: ${d.error || d.result || 'No successful result returned.'}`,
    success ? 'success' : 'error');
  renderTabs();
}

/* ====== BROWSER CENTER CONTROLLER (C-03) ====== */
function bcNav() {
  const inp = $('bc-url');
  if (!inp || !inp.value.trim()) return;
  let url = inp.value.trim();
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'https://' + url;
  }
  const sp = $('bc-spinner'); if (sp) sp.style.display = 'block';
  send({ type: 'browser_navigate', url: url });
  termPrint(`🌐 Browser navigating to: ${url}`, 'info');
}

function stlAct(action) {
  send({ type: 'browser_action', action: action });
}

function bcClick(evt) {
  const screen = $('bc-screen');
  if (!screen || !screen.naturalWidth) return;
  const rect = screen.getBoundingClientRect();
  const clickX = evt.clientX - rect.left;
  const clickY = evt.clientY - rect.top;
  const normX = Math.round((clickX / rect.width) * 1280);
  const normY = Math.round((clickY / rect.height) * 800);
  send({ type: 'browser_click', x: normX, y: normY });
}

function bcWheel(evt) {
  send({ type: 'browser_wheel', deltaY: evt.deltaY });
}

function _bcApplyFrame(d) {
  const sp = $('bc-spinner'); if (sp) sp.style.display = 'none';
  const screen = $('bc-screen');
  const empty = $('bc-empty');
  const urlInp = $('bc-url');
  if (screen && d.image) {
    const src = d.image.startsWith('data:') ? d.image : `data:image/jpeg;base64,${d.image}`;
    screen.src = src;
    screen.style.display = 'block';
    if (empty) empty.style.display = 'none';
  }
  if (urlInp && d.url) urlInp.value = d.url;
}

function _bcApplyResult(d) {
  const sp = $('bc-spinner'); if (sp) sp.style.display = 'none';
  if (d.text || d.result) {
    termPrint(`🌐 Browser result: ${d.text || JSON.stringify(d.result)}`, 'info');
  }
}

function sfToggle() {
  const b = $('sf-body'), t = $('sf-toggle');
  if (!b) return;
  const hidden = b.style.display === 'none';
  b.style.display = hidden ? 'block' : 'none';
  if (t) t.textContent = hidden ? '▼' : '▲';
}

function sfSend() {
  const inp = $('sf-input');
  if (!inp || !inp.value.trim()) return;
  const text = inp.value.trim();
  inp.value = '';
  send({ type: 'browser_agent_step', text: text });
  const steps = $('sf-steps');
  if (steps) {
    const s = document.createElement('div');
    s.textContent = `▸ ${text}`;
    steps.appendChild(s);
  }
}

/* ====== INTERACTIVE TERMINAL (C-04) ====== */

/* Webula embedded real PowerShell session via Windows ConPTY. */
window._bottomPty=null;
window._bottomPtyFit=null;
window._bottomPtyStarted=false;
function webulaTerminalStart(){
  const container=$('term-pty');
  if(!container || window._bottomPtyStarted)return;
  if(typeof Terminal==='undefined'){
    container.textContent='xterm.js failed to load. Check your network and refresh.';
    return;
  }
  if(!window._bottomPty){
    window._bottomPty=new Terminal({
      cursorBlink:true,fontSize:12,fontFamily:'Consolas,monospace',
      theme:{background:'#080b13',foreground:'#d2eafa',cursor:'#73f7c3'}
    });
    if(typeof FitAddon!=='undefined'&&FitAddon.FitAddon){
      window._bottomPtyFit=new FitAddon.FitAddon();
      window._bottomPty.loadAddon(window._bottomPtyFit);
    }
    window._bottomPty.open(container);
    window._bottomPty.onData(data=>send({type:'terminal_input',data}));
    new ResizeObserver(()=>{
      if(termMode==='terminal'&&window._bottomPtyFit){
        window._bottomPtyFit.fit();
        send({type:'terminal_resize',cols:window._bottomPty.cols,rows:window._bottomPty.rows});
      }
    }).observe(container);
  }
  if(window._bottomPtyFit)window._bottomPtyFit.fit();
  window._bottomPtyStarted=true;
  window._bottomPty.writeln('\x1b[33mStarting Windows PowerShell ConPTY session…\x1b[0m');
  send({type:'terminal_open'});
}
function webulaTerminalStop(){
  send({type:'terminal_close'});
  window._bottomPtyStarted=false;
}
function webulaTerminalStatus(d){
  if(d.status==='started'){
    window._bottomPty?.writeln('\x1b[32mConnected to '+d.cwd+'\x1b[0m');
    window._bottomPty?.focus();
  }else{
    window._bottomPtyStarted=false;
    window._bottomPty?.writeln('\r\n\x1b[33m'+String(d.message||d.status)+'\x1b[0m');
  }
}

window._xterm = null;
window._xtermFit = null;

function _xtermInit() {
  if (window._xterm || typeof Terminal === 'undefined') return;
  const container = $('xterm-container');
  if (!container) return;
  try {
    window._xterm = new Terminal({
      theme: {
        background: '#08080f',
        foreground: '#00ff99',
        cursor: '#00ff99',
        selection: 'rgba(255,0,255,0.3)',
        black: '#000000',
        red: '#ff5555',
        green: '#00ff99',
        yellow: '#f1c40f',
        blue: '#0088ff',
        magenta: '#ff00ff',
        cyan: '#00ffff',
        white: '#ffffff'
      },
      fontFamily: 'Consolas, monospace',
      fontSize: 12,
      lineHeight: 1.3,
      cursorBlink: true
    });

    if (typeof FitAddon !== 'undefined' && FitAddon.FitAddon) {
      window._xtermFit = new FitAddon.FitAddon();
      window._xterm.loadAddon(window._xtermFit);
    }

    window._xterm.open(container);
    if (window._xtermFit) window._xtermFit.fit();

    window._xterm.writeln('\x1b[35m⚡ SparkByte Omni Interactive Host Terminal\x1b[0m');
    window._xterm.writeln('\x1b[32mJulia Environment Native Runtime Ready.\x1b[0m\r\n');

    let currentLine = '';
    window._xterm.onData(data => {
      if (data === '\r') {
        window._xterm.write('\r\n');
        if (currentLine.trim()) {
          send({ type: 'terminal_input', data: currentLine });
          currentLine = '';
        }
      } else if (data === '\u007F') {
        if (currentLine.length > 0) {
          currentLine = currentLine.slice(0, -1);
          window._xterm.write('\b \b');
        }
      } else {
        currentLine += data;
        window._xterm.write(data);
      }
    });
  } catch (err) {
    console.warn('xterm.js initialization warning:', err);
  }
}

function _xtermClear() {
  if (window._xterm) window._xterm.clear();
}

function _handleTerminalOutput(d) {
  const out = d.output || d.text || '';
  if (window._xterm) {
    window._xterm.write(out.replace(/\n/g, '\r\n'));
  }
  termPrint(out);
}

/* ====== SAFETY APPROVAL GATE ====== */
window._pendingConfirmId = null;

function _displayApprovalModal(id, text, toolName) {
  window._pendingConfirmId = id;
  const ov = $('approval-overlay');
  const desc = $('appr-prompt-text');
  const cmd = $('appr-cmd-preview');
  if (desc) desc.textContent = text || 'Dangerous operation requested:';
  if (cmd) cmd.textContent = toolName || 'execute_command';
  if (ov) ov.classList.add('visible');

  function keyHandler(e) {
    if (e.key === 'Enter') {
      window.removeEventListener('keydown', keyHandler);
      _handleApprovalResponse(true);
    } else if (e.key === 'Escape') {
      window.removeEventListener('keydown', keyHandler);
      _handleApprovalResponse(false);
    }
  }
  window.addEventListener('keydown', keyHandler);
}

function _handleApprovalResponse(approved) {
  const id = window._pendingConfirmId;
  if (!id) return;
  const ov = $('approval-overlay');
  if (ov) ov.classList.remove('visible');
  window._pendingConfirmId = null;
  send({ type: 'confirm_response', id: id, answer: !!approved });
  termPrint((approved ? '✓ Approved: ' : '✕ Denied: ') + id, approved ? 'success' : 'warn');
}

/* ====== REST SETTINGS & DYNAMIC CATALOG MANAGERS ====== */
window.EngineSettings = {
  async loadConfig() {
    try {
      const resp = await fetch('/api/config');
      const data = await resp.json();
      if (data.ok && data.config) {
        this.applyToInputs(data.config);
        if(_backendConfirmed)syncBackendState(_backendConfirmed);
      }
    } catch (err) {
      console.warn('Failed to load /api/config:', err);
    }
  },

  applyToInputs(cfg) {
    // 1. Models & Roles
    if (cfg.current_model) {
      this.setSelectValue('cfg-current-model', cfg.current_model);
      this.setSelectValue('settings-model', cfg.current_model);
      // Live server/backend_state controls the top model; config can lag behind it.
    }
    if (cfg.brain_model) this.setSelectValue('cfg-brain-model', cfg.brain_model);
    if (cfg.tool_model) this.setSelectValue('cfg-tool-model', cfg.tool_model);
    if (cfg.reviewer_model) this.setSelectValue('cfg-reviewer-model', cfg.reviewer_model);
    if (cfg.fallback_models) this.setInputValue('cfg-fallback-models', Array.isArray(cfg.fallback_models) ? cfg.fallback_models.join(', ') : cfg.fallback_models);
    if (cfg.reasoning_effort) this.setSelectValue('cfg-reasoning-effort', cfg.reasoning_effort);

    // 2. Providers & Credentials
    if (cfg.active_provider) this.setSelectValue('cfg-active-provider', cfg.active_provider);
    if (cfg.openrouter_endpoint) this.setInputValue('cfg-openrouter-endpoint', cfg.openrouter_endpoint);
    if (cfg.openrouter_timeout) this.setInputValue('cfg-openrouter-timeout', cfg.openrouter_timeout);
    if (cfg.ollama_endpoint) this.setInputValue('cfg-ollama-endpoint', cfg.ollama_endpoint);
    if (cfg.gemini_endpoint) this.setInputValue('cfg-gemini-endpoint', cfg.gemini_endpoint);

    // Credential Badges & Masked Previews
    this.updateCredentialBadge('openrouter', cfg.has_openrouter_key, cfg.openrouter_key_preview, 'cfg-openrouter-key');
    this.updateCredentialBadge('gemini', cfg.has_gemini_key, cfg.gemini_key_preview, 'cfg-gemini-key');
    this.updateCredentialBadge('openai', cfg.has_openai_key, cfg.openai_key_preview, 'cfg-openai-key');
    this.updateCredentialBadge('xai', cfg.has_xai_key, cfg.xai_key_preview, 'cfg-xai-key');
    this.updateCredentialBadge('cerebras', cfg.has_cerebras_key, cfg.cerebras_key_preview, 'cfg-cerebras-key');
    this.updateCredentialBadge('github', cfg.has_github_token, cfg.github_token_preview, 'cfg-github-token');

    // 3. Sampling
    this.setRangeValue('cfg-default-temperature', 'cfg-default-temperature-val', cfg.default_temperature, 0.7);
    this.setRangeValue('cfg-default-top-p', 'cfg-default-top-p-val', cfg.default_top_p, 0.95);
    this.setInputValue('cfg-max-tokens', cfg.max_tokens || 4096);
    this.setCheckboxValue('cfg-stream-responses', cfg.stream_responses !== false);

    // 4. Agents & Teamwork
    this.setInputValue('cfg-default-agent-name', cfg.default_agent_name || 'SparkByte');
    this.setInputValue('cfg-agents-dir', cfg.agents_dir || 'agents');
    this.setInputValue('cfg-teamwork-concurrency', cfg.teamwork_concurrency || 4);
    this.setCheckboxValue('cfg-worktree-isolation', cfg.worktree_isolation !== false);
    this.setSelectValue('cfg-reviewer-gate-mode', cfg.reviewer_gate_mode || 'strict');

    // 5. Agent States
    this.setInputValue('cfg-mpf-registry-file', cfg.mpf_registry_file || 'agents/Agents.mpf.json');
    this.setInputValue('cfg-behavior-states-file', cfg.behavior_states_file || 'behavior_states.json');
    this.setInputValue('cfg-signal-lexicon-file', cfg.signal_lexicon_file || 'signal_lexicon.json');
    this.setRangeValue('cfg-drift-threshold', 'cfg-drift-threshold-val', cfg.drift_threshold, 0.75);
    this.setSelectValue('cfg-rhythm-pacing', cfg.rhythm_pacing || 'normal');

    // 6. Chat
    this.setInputValue('cfg-history-length', cfg.history_length || 20);
    this.setSelectValue('cfg-context-budget-strategy', cfg.context_budget_strategy || 'sliding_window');
    this.setCheckboxValue('cfg-show-token-counter', cfg.show_token_counter !== false);
    this.setCheckboxValue('cfg-autosave-sessions', cfg.autosave_sessions !== false);

    // 8. Workspaces
    this.setInputValue('cfg-root-dir', cfg.root_dir || '');
    this.setCheckboxValue('cfg-workspace-boundary', cfg.workspace_boundary !== false);
    this.setInputValue('cfg-allowed-extensions', cfg.allowed_extensions || '.jl,.json,.toml,.py,.md,.txt,.html,.css,.js');
    this.setCheckboxValue('cfg-git-tracking', cfg.git_tracking !== false);

    // 9. Safety
    this.setCheckboxValue('cfg-safety-on', cfg.safety_on !== false);
    this.setCheckboxValue('cfg-require-confirm', !!cfg.require_confirm);
    this.setInputValue('cfg-deny-list-commands', cfg.deny_list_commands || 'rm -rf,mkfs,dd,format,shutdown');
    this.setInputValue('cfg-approval-timeout', cfg.approval_timeout || 60);

    // 10. Browser
    this.setCheckboxValue('cfg-browser-headless', cfg.browser_headless !== false);
    this.setInputValue('cfg-browser-timeout', cfg.browser_timeout || 30);
    this.setInputValue('cfg-browser-viewport-w', cfg.browser_viewport_w || 1280);
    this.setInputValue('cfg-browser-viewport-h', cfg.browser_viewport_h || 720);
    this.setCheckboxValue('cfg-browser-screenshot-error', cfg.screenshot_on_error !== false);

    // 11. Memory
    this.setInputValue('cfg-memory-db-path', cfg.memory_db_path || 'data/sparkbyte_memory.db');
    this.setSelectValue('cfg-wal-checkpoint-mode', cfg.wal_checkpoint_mode || 'PASSIVE');
    this.setInputValue('cfg-memory-retention-days', cfg.memory_retention_days || 90);
    this.setRangeValue('cfg-memory-budget-pct', 'cfg-memory-budget-pct-val', cfg.context_memory_pct, 30);

    // 12. Voice
    this.setCheckboxValue('cfg-tts-enabled', !!cfg.tts_enabled);
    this.setSelectValue('cfg-tts-provider', cfg.tts_provider || 'piper');
    this.setRangeValue('cfg-tts-rate', 'cfg-tts-rate-val', cfg.tts_rate, 1.0);
    this.setRangeValue('cfg-tts-volume', 'cfg-tts-volume-val', cfg.tts_volume, 80);

    // 13. Advanced / Julia
    this.setInputValue('cfg-host', cfg.host || '127.0.0.1');
    this.setInputValue('cfg-port', cfg.port || 8081);
    this.setCheckboxValue('cfg-debug-mode', !!cfg.debug_mode);
    this.setSelectValue('cfg-log-level', cfg.log_level || 'info');
    this.setInputValue('cfg-master-file', cfg.master_file || 'JLframe_Engine_Framework.json');

    // 14. Tools
    this.setInputValue('cfg-tool-timeout', cfg.tool_timeout || 120);
    this.setInputValue('cfg-max-loops', cfg.max_loops || 20);
    this.setCheckboxValue('cfg-forge-enabled', cfg.forge_enabled !== false);
    this.setCheckboxValue('cfg-forge-ast-check', cfg.ast_security_check !== false);

    // 15. Automations
    this.setCheckboxValue('cfg-scheduler-enabled', cfg.scheduler_enabled !== false);
    this.setInputValue('cfg-scheduler-interval', cfg.scheduler_interval_s || 60);
    this.setInputValue('cfg-scheduler-retries', cfg.scheduler_retries || 3);
  },

  updateCredentialBadge(provider, hasKey, preview, inputId) {
    const badge = $(`${provider}-key-status`);
    const input = $(inputId);
    if (badge) {
      if (hasKey) {
        badge.textContent = `SET (${preview || '✓'})`;
        badge.className = 'sm-badge ok';
      } else {
        badge.textContent = 'NOT SET';
        badge.className = 'sm-badge missing';
      }
    }
    if (input) {
      input.value = '';
      input.placeholder = hasKey ? (preview || 'Key is configured') : 'Enter API Key...';
    }
  },

  setInputValue(id, val) { const el = $(id); if (el && val !== undefined) el.value = val; },
  setSelectValue(id, val) { const el = $(id); if (el && val !== undefined) el.value = val; },
  setCheckboxValue(id, val) { const el = $(id); if (el && val !== undefined) el.checked = !!val; },
  setRangeValue(id, labelId, val, def) {
    const el = $(id);
    const lbl = $(labelId);
    const finalVal = val !== undefined ? val : def;
    if (el) el.value = finalVal;
    if (lbl) lbl.textContent = finalVal;
  }
};

window.ModelCatalogManager = {
  models: [],

  async fetchCatalog(forceRefresh = false) {
    const refreshBtn = $('btn-refresh-catalog');
    if (refreshBtn) {
      refreshBtn.disabled = true;
      refreshBtn.textContent = '↻ Fetching...';
    }

    try {
      const endpoint = forceRefresh ? '/api/models/refresh' : '/api/models';
      const method = forceRefresh ? 'POST' : 'GET';
      const resp = await fetch(endpoint, { method });
      const data = await resp.json();

      if (data.ok && Array.isArray(data.models)) {
        this.models = data.models;
        this.populateAllModelDropdowns();
        termPrint(`✓ Model catalog loaded (${data.count} models available).`, 'info');
      } else {
        throw new Error(data.error || 'Failed to parse model list');
      }
    } catch (err) {
      console.warn('Dynamic catalog fetch failed; fallback to manual input:', err);
      termPrint(`⚠ Catalog refresh warning: ${err.message}`, 'warn');
    } finally {
      if (refreshBtn) {
        refreshBtn.disabled = false;
        refreshBtn.textContent = '↻ Refresh Catalog';
      }
    }
  },

  populateAllModelDropdowns() {
    const targetSelectIds = [
      'model-select',
      'cfg-current-model',
      'cfg-brain-model',
      'cfg-tool-model',
      'cfg-reviewer-model',
      'settings-model'
    ];

    const groups = {};
    for (const m of this.models) {
      const vendor = m.provider || (m.id.includes('/') ? m.id.split('/')[0] : 'other');
      const vendorName = vendor.charAt(0).toUpperCase() + vendor.slice(1);
      if (!groups[vendorName]) groups[vendorName] = [];
      groups[vendorName].push(m);
    }

    for (const selId of targetSelectIds) {
      const sel = $(selId);
      if (!sel) continue;

      const previousValue = sel.value;
      let html = '';

      for (const [vendor, list] of Object.entries(groups)) {
        html += `<optgroup label="── ${vendor} ──">`;
        for (const m of list) {
          const badges = [];
          if (m.supports_tools) badges.push('🛠');
          if (m.supports_vision) badges.push('👁');
          if (m.supports_reasoning) badges.push('🧠');
          const badgeStr = badges.length > 0 ? ` [${badges.join('')}]` : '';
          const ctxStr = m.context_length ? ` (${Math.round(m.context_length / 1000)}k)` : '';
          html += `<option value="${m.id}">${m.name || m.id}${ctxStr}${badgeStr}</option>`;
        }
        html += `</optgroup>`;
      }

      html += `<optgroup label="── Custom ──"><option value="custom">🔧 Custom Model ID...</option></optgroup>`;
      sel.innerHTML = html;

      if (previousValue) {
        this.selectModelWithFallback(sel, previousValue);
      }
      if(_backendConfirmed && ['model-select','cfg-current-model','settings-model'].includes(selId)){
        ensureModelValue(sel,_backendConfirmed.model);
      }
    }
  },

  selectModelWithFallback(selectEl, modelId) {
    let exists = false;
    for (let i = 0; i < selectEl.options.length; i++) {
      if (selectEl.options[i].value === modelId) {
        selectEl.selectedIndex = i;
        exists = true;
        break;
      }
    }
    if (!exists && modelId && modelId !== 'custom') {
      const opt = document.createElement('option');
      opt.value = modelId;
      opt.textContent = `${modelId} (Custom)`;
      opt.selected = true;
      selectEl.appendChild(opt);
    }
  }
};

async function testProviderConnection() {
  const btn = $('btn-test-provider');
  const resultBox = $('provider-test-result');
  const provider = $('cfg-active-provider')?.value || 'openrouter';

  if (btn) {
    btn.disabled = true;
    btn.textContent = '⚡ Testing...';
  }
  if (resultBox) {
    resultBox.innerHTML = `<span style="color:var(--dim);">Testing connection to ${provider}...</span>`;
  }

  try {
    const resp = await fetch('/api/provider/test', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ provider })
    });
    const data = await resp.json();

    if (data.ok) {
      const lat = Math.round(data.latency_ms || 0);
      let latColor = 'var(--green)';
      if (lat > 1500) latColor = 'var(--orange, #ff9900)';
      else if (lat > 500) latColor = 'var(--yellow)';

      resultBox.innerHTML = `
        <span class="sm-badge ok">✓ CONNECTED</span>
        <span style="color:${latColor}; margin-left:8px; font-weight:bold;">${lat}ms</span>
        <span style="color:var(--dim); margin-left:8px;">(${data.models_available || 0} models)</span>
      `;
      termPrint(`✓ Provider test succeeded: ${provider} responded in ${lat}ms.`, 'success');
    } else {
      resultBox.innerHTML = `
        <span class="sm-badge missing">✕ FAILED</span>
        <span style="color:#f44; margin-left:8px;">${data.error || 'Connection refused'}</span>
      `;
      termPrint(`✕ Provider test failed for ${provider}: ${data.error}`, 'error');
    }
  } catch (err) {
    if (resultBox) resultBox.innerHTML = `<span class="sm-badge missing">✕ ERROR</span> <span style="color:#f44;">${err.message}</span>`;
  } finally {
    if (btn) {
      btn.disabled = false;
      btn.textContent = '⚡ Test Connection';
    }
  }
}

async function runWalCheckpoint() {
  try {
    termPrint('💾 Running SQLite PRAGMA wal_checkpoint...', 'info');
    const resp = await fetch('/api/config', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ wal_checkpoint_mode: $('cfg-wal-checkpoint-mode')?.value || 'PASSIVE' })
    });
    const res = await resp.json();
    if (res.ok) termPrint('✓ SQLite WAL checkpoint completed.', 'success');
  } catch (err) {
    termPrint(`✕ WAL checkpoint error: ${err.message}`, 'error');
  }
}

async function saveEngineSettings() {
  const payload = {};
  const errors = [];

  // Models
  const curModel = $('cfg-current-model')?.value;
  if (curModel && curModel !== 'custom') payload.current_model = curModel;
  const brainModel = $('cfg-brain-model')?.value;
  if (brainModel && brainModel !== 'custom') payload.brain_model = brainModel;
  const toolModel = $('cfg-tool-model')?.value;
  if (toolModel && toolModel !== 'custom') payload.tool_model = toolModel;
  const reviewerModel = $('cfg-reviewer-model')?.value;
  if (reviewerModel && reviewerModel !== 'custom') payload.reviewer_model = reviewerModel;
  const fallbackStr = $('cfg-fallback-models')?.value;
  if (fallbackStr !== undefined) {
    payload.fallback_models = fallbackStr.split(',').map(s => s.trim()).filter(Boolean);
  }
  const reasoning = $('cfg-reasoning-effort')?.value;
  if (reasoning) payload.reasoning_effort = reasoning;

  // Providers
  payload.active_provider = $('cfg-active-provider')?.value || 'openrouter';
  const orEndpoint = $('cfg-openrouter-endpoint')?.value?.trim();
  if (orEndpoint) {
    if (!orEndpoint.startsWith('http://') && !orEndpoint.startsWith('https://')) {
      errors.push('OpenRouter endpoint must start with http:// or https://');
    } else payload.openrouter_endpoint = orEndpoint;
  }
  const timeoutVal = parseInt($('cfg-openrouter-timeout')?.value, 10);
  if (!isNaN(timeoutVal)) {
    if (timeoutVal < 1 || timeoutVal > 600) errors.push('OpenRouter timeout must be between 1 and 600s');
    else payload.openrouter_timeout = timeoutVal;
  }

  // Credentials
  const creds = [
    ['cfg-openrouter-key', 'openrouter_api_key'],
    ['cfg-gemini-key', 'gemini_api_key'],
    ['cfg-openai-key', 'openai_api_key'],
    ['cfg-xai-key', 'xai_api_key'],
    ['cfg-cerebras-key', 'cerebras_api_key'],
    ['cfg-github-token', 'github_token']
  ];
  for (const [id, key] of creds) {
    const val = $(id)?.value?.trim();
    if (val && val.length > 0) payload[key] = val;
  }

  // Sampling
  const tempVal = parseFloat($('cfg-default-temperature')?.value);
  if (!isNaN(tempVal)) {
    if (tempVal < 0.0 || tempVal > 2.0) errors.push('Temperature must be between 0.0 and 2.0');
    else payload.default_temperature = tempVal;
  }
  const topPVal = parseFloat($('cfg-default-top-p')?.value);
  if (!isNaN(topPVal)) {
    if (topPVal < 0.0 || topPVal > 1.0) errors.push('Top-P must be between 0.0 and 1.0');
    else payload.default_top_p = topPVal;
  }
  const maxTokensVal = parseInt($('cfg-max-tokens')?.value, 10);
  if (!isNaN(maxTokensVal)) {
    if (maxTokensVal < 1 || maxTokensVal > 128000) errors.push('Max Tokens must be between 1 and 128000');
    else payload.max_tokens = maxTokensVal;
  }

  // Network & Runtime
  const hostVal = $('cfg-host')?.value?.trim();
  if (hostVal) payload.host = hostVal;
  const portVal = parseInt($('cfg-port')?.value, 10);
  if (!isNaN(portVal)) {
    if (portVal < 1024 || portVal > 65535) errors.push('Port must be between 1024 and 65535');
    else payload.port = portVal;
  }
  const logVal = $('cfg-log-level')?.value;
  if (logVal) payload.log_level = logVal;
  const dbgVal = $('cfg-debug-mode')?.checked;
  if (dbgVal !== undefined) payload.debug_mode = dbgVal;

  if (errors.length > 0) {
    alert(`Validation errors:\n• ${errors.join('\n• ')}`);
    return;
  }

  try {
    const resp = await fetch('/api/config', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload)
    });
    const result = await resp.json();
    if (result.ok) {
      termPrint(`✓ Settings saved successfully (${(result.updated || []).join(', ')}).`, 'success');
      send({type:'backend_get'});
      window.EngineSettings.loadConfig();
      closeSettings();
    } else {
      alert(`Server rejected configuration:\n${(result.errors || []).join('\n')}`);
    }
  } catch (err) {
    console.error('Save configuration failed:', err);
    alert(`Failed to save configuration: ${err.message}`);
  }
}

/* ====== EDITOR ====== */
codeEditor.addEventListener('input',()=>{
  if(activeTab>=0){tabs[activeTab].content=codeEditor.value;tabs[activeTab].dirty=true;renderTabs();}
});
codeEditor.addEventListener('keydown',e=>{
  // Tab key inserts spaces
  if(e.key==='Tab'){e.preventDefault();const s=codeEditor.selectionStart,end=codeEditor.selectionEnd;codeEditor.value=codeEditor.value.substring(0,s)+'    '+codeEditor.value.substring(end);codeEditor.selectionStart=codeEditor.selectionEnd=s+4;codeEditor.dispatchEvent(new Event('input'));}
  // Ctrl+S saves
  if(e.ctrlKey&&e.key==='s'){e.preventDefault();saveCurrentFile();}
  // Ctrl+Shift+F find in files
  if(e.ctrlKey&&e.shiftKey&&e.key==='F'){e.preventDefault();toggleSearch();searchInput.focus();}
});
codeEditor.addEventListener('click',updateCursor);
codeEditor.addEventListener('keyup',updateCursor);
function updateCursor(){
  const v=codeEditor.value,s=codeEditor.selectionStart;
  const lines=v.substring(0,s).split('\n');
  sbPos.textContent='Ln '+lines.length+', Col '+lines[lines.length-1].length;
}

function saveCurrentFile(){
  if(activeTab<0)return;
  const t=tabs[activeTab];
  send({type:'builder_cmd',cmd:'write_file',path:t.path,content:t.content});
  t.dirty=false;renderTabs();
  termPrint('saved: '+t.path,'info');
}

function updateStatus(){
  if(activeTab>=0){
    const t=tabs[activeTab];
    sbFile.textContent=t.path;
    const ext=t.path.split('.').pop();
    if(ext==='jl')sbLang.textContent='Julia'; else if(ext==='py')sbLang.textContent='Python'; else if(ext==='json')sbLang.textContent='JSON'; else if(ext==='toml')sbLang.textContent='TOML'; else if(ext==='md')sbLang.textContent='Markdown'; else sbLang.textContent=ext.toUpperCase();
  }else{sbFile.textContent='No file';sbLang.textContent='';}
}

/* ====== TERMINAL ====== */
function termPrint(text,cls){
  const el=document.createElement('div');
  el.className='term-line'+(cls?' '+cls:'');
  el.textContent=text;
  const telem=$('term-telemetry');
  if(telem && ['cog-thought','cog-state','cog-state-label','cog-tool-start','cog-tool-done','cog-tool-error','cog-tool-called','cog-forge-start','cog-forge-done','cog-api','cog-divider','thought','forge'].includes(cls)){
    const copy=el.cloneNode(true);telem.appendChild(copy);
    while(telem.children.length>300)telem.removeChild(telem.firstChild);
    telem.scrollTop=telem.scrollHeight;
  }
  terminal.appendChild(el);
  while(terminal.children.length > 300){
    terminal.removeChild(terminal.firstChild);
  }
  terminal.scrollTop=terminal.scrollHeight;
}
function tracePrint(data){
  const output=$('terminal-output');
  if(!output) return;
  const el=document.createElement('div');
  el.className='term-line full-trace';
  el.textContent='◆ STREAM '+JSON.stringify(data,null,2);
  output.appendChild(el);
  while(output.children.length > 200){
    output.removeChild(output.firstChild);
  }
  output.scrollTop=output.scrollHeight;
  termOutputBuf.push(data);
  if(termOutputBuf.length > 200) termOutputBuf.shift();
}
function clearTerm(){terminal.innerHTML='';$('terminal-output').innerHTML='';$('term-telemetry').innerHTML='';termOutputBuf.length=0;}

function switchTermTab(mode,el){
  termMode=mode;
  document.querySelectorAll('#term-header .term-tab').forEach(t=>t.classList.remove('active'));
  el.classList.add('active');
  terminal.style.display='none';
  $('term-pty').style.display=mode==='terminal'?'block':'none';
  if(mode==='terminal')setTimeout(webulaTerminalStart,20);
  $('term-telemetry').style.display=mode==='telemetry'?'block':'none';
  $('term-input-wrap').style.display='none';
  $('terminal-output').style.display=mode==='output'?'block':'none';
}

termInput.addEventListener('keydown',e=>{
  if(e.key==='Enter'&&termInput.value.trim()){
    const cmd=termInput.value.trim();
    termPrint('▸ '+cmd);
    termHistory.unshift(cmd);termHistIdx=-1;

    // Built-in commands
    if(cmd==='clear'){clearTerm();}
    else if(cmd.startsWith('run ')){
      const path=cmd.slice(4).trim();
      const ext=path.split('.').pop();
      const lang=ext==='py'?'python':'julia';
      send({type:'builder_cmd',cmd:'execute',code:'include("'+path+'")',lang});
    }
    else if(cmd.startsWith('open ')){openFile(cmd.slice(5).trim());}
    else if(cmd==='ls'||cmd==='dir'){loadFileTree();termPrint('(see file tree)','info');}
    else if(cmd.startsWith('save')){saveCurrentFile();}
    else if(cmd.startsWith('/') || cmd.startsWith('openrouter ') || cmd.startsWith('key ') || cmd.startsWith('gear ') || cmd==='settings' || cmd==='help'){
      const slashCmd = cmd.startsWith('/') ? cmd : '/' + cmd;
      send({type:'user_msg',text:slashCmd,chat_mode:true});
      termPrint('⚡ Slash command sent: ' + slashCmd, 'info');
    }
    else{send({type:'builder_cmd',cmd:'terminal_exec',command:cmd});}

    termInput.value='';
  }
  if(e.key==='ArrowUp'&&termHistory.length){termHistIdx=Math.min(termHistIdx+1,termHistory.length-1);termInput.value=termHistory[termHistIdx];}
  if(e.key==='ArrowDown'){termHistIdx=Math.max(termHistIdx-1,-1);termInput.value=termHistIdx>=0?termHistory[termHistIdx]:'';}
});


/* ====== USER TEXT FLAGS ====== */
const flagKey='sparkbyte_operator_flags_v1';
let flagTarget=null;
const flagButton=document.createElement('button');
flagButton.id='flag-selection-action';flagButton.textContent='⚑ Flag selection';
Object.assign(flagButton.style,{position:'fixed',display:'none',zIndex:'100100',padding:'7px 10px',background:'#16415b',color:'#e1ffff',border:'1px solid #6bcee7',borderRadius:'6px',cursor:'pointer'});
document.body.appendChild(flagButton);
const flagPanel=document.createElement('section');flagPanel.id='flag-review-panel';
Object.assign(flagPanel.style,{position:'fixed',display:'none',right:'20px',top:'8%',width:'min(430px,calc(100vw - 40px))',maxHeight:'82vh',overflowY:'auto',zIndex:'100101',padding:'16px',boxSizing:'border-box',background:'#0b1b2a',color:'#dbf7ff',border:'1px solid #6bcee7',borderRadius:'8px',boxShadow:'0 12px 35px #000b'});
flagPanel.innerHTML='<div style="display:flex;justify-content:space-between"><strong>⚑ Operator Flags</strong><button id="flag-close">✕</button></div><p style="font-size:12px">Highlight unwanted text in chat or the editor. Save it for source review. No code is changed automatically.</p><textarea id="flag-quote" rows="3" maxlength="1800" placeholder="Text to flag" style="width:100%;box-sizing:border-box;background:#132d3d;color:white"></textarea><input id="flag-note" maxlength="450" placeholder="Why should this be removed?" style="width:100%;box-sizing:border-box;margin-top:7px;background:#132d3d;color:white"><div style="margin:10px 0"><button id="flag-save">Save flag</button> <button id="flag-export">Export JSON</button></div><div id="flag-records"></div>';
document.body.appendChild(flagPanel);
const flagOpenBtn=document.createElement('button');flagOpenBtn.textContent='⚑ FLAGS';flagOpenBtn.title='Review unwanted text';flagOpenBtn.style.cssText='background:#12384b;border:1px solid #538ca8;color:#ceefff;border-radius:5px;padding:3px 6px;font-size:10px;cursor:pointer';
$('chat-header')?.appendChild(flagOpenBtn);
function flagList(){try{const x=JSON.parse(localStorage.getItem(flagKey)||'[]');return Array.isArray(x)?x:[];}catch{return [];}}
function flagRender(){const el=$('flag-records');el.replaceChildren();flagList().slice().reverse().forEach(r=>{const row=document.createElement('div');row.style.cssText='border:1px solid #366079;border-radius:6px;padding:8px;margin:7px 0;font-size:11px;overflow-wrap:anywhere';const meta=document.createElement('small');meta.textContent=(r.source||'')+' | '+(r.model||'')+' | '+r.date;const q=document.createElement('blockquote');q.textContent=r.quote;q.style.cssText='border-left:2px solid #ecc27c;padding-left:8px;margin:8px 0';const note=document.createElement('div');note.textContent=r.note||'';const remove=document.createElement('button');remove.textContent='Unflag';remove.onclick=()=>{localStorage.setItem(flagKey,JSON.stringify(flagList().filter(v=>v.id!==r.id)));flagRender();};row.append(meta,q,note,remove);el.appendChild(row);});flagOpenBtn.textContent='⚑ FLAGS ('+flagList().length+')';}
function flagOpen(){flagPanel.style.display='block';flagButton.style.display='none';flagRender();}
function flagCapture(){const quote=String(window.getSelection()||'').trim();const edit=$('code-editor');const editorText=document.activeElement===edit?edit.value.slice(edit.selectionStart,edit.selectionEnd).trim():'';const sel=window.getSelection();const anchor=sel?.anchorNode?.parentElement;const inChat=!!anchor?.closest('#chat');const inPreview=!!anchor?.closest('#webula-selection-preview');if(!editorText&&!inChat&&!inPreview){flagButton.style.display='none';return;}const text=(editorText||quote).slice(0,1800);if(!text){flagButton.style.display='none';return;}flagTarget={quote:text,source:editorText?'editor':inPreview?'preview':'chat',agent:$('agent-select')?.value||'',model:$('model-select')?.value||'',file:tabs[activeTab]?.path||'',range:inChat&&sel.rangeCount?sel.getRangeAt(0).cloneRange():null};const r=sel.rangeCount?sel.getRangeAt(0).getBoundingClientRect():null;flagButton.style.left=Math.max(4,Math.min((r?.left||150),innerWidth-160))+'px';flagButton.style.top=Math.max(4,Math.min((r?.bottom||100)+5,innerHeight-45))+'px';flagButton.style.display='block';}
document.addEventListener('mouseup',()=>setTimeout(flagCapture,0));
flagButton.addEventListener('click',()=>{if(!flagTarget)return;$('flag-quote').value=flagTarget.quote;$('flag-note').value='';flagOpen();});
flagOpenBtn.onclick=()=>{$('flag-quote').value='';$('flag-note').value='';flagTarget=null;flagOpen();};
$('flag-close').onclick=()=>flagPanel.style.display='none';
$('flag-save').onclick=()=>{const quote=$('flag-quote').value.trim().slice(0,1800);if(!quote)return alert('Select or enter text first.');const r={id:Date.now()+'-'+Math.random().toString(36).slice(2,8),quote,note:$('flag-note').value.trim().slice(0,450),date:new Date().toISOString(),source:flagTarget?.source||'manual',agent:flagTarget?.agent||'',model:flagTarget?.model||'',file:flagTarget?.file||'',status:'pending_review'};const rows=flagList();rows.push(r);localStorage.setItem(flagKey,JSON.stringify(rows.slice(-250)));try{if(flagTarget?.range){const mark=document.createElement('mark');mark.style.background='#c88e4399';mark.appendChild(flagTarget.range.extractContents());flagTarget.range.insertNode(mark);}}catch{}flagTarget=null;$('flag-quote').value='';$('flag-note').value='';flagRender();};
$('flag-export').onclick=()=>{const blob=new Blob([JSON.stringify({format:'sparkbyte-operator-flags-v1',flags:flagList()},null,2)],{type:'application/json'});const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download='sparkbyte-operator-flags.json';document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),1000);};
flagRender();

/* ====== CHAT ====== */
function appendChat(html){const d=document.createElement('div');d.innerHTML=html;chat.appendChild(d.firstElementChild||d);chat.scrollTop=chat.scrollHeight;}
function escHtml(s){return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');}
function toggleThink(id){
  const el=document.getElementById(id);
  if(!el) return;
  const expanded=el.classList.toggle('expanded');
  el.querySelector('.think-toggle').textContent=expanded?'▼ collapse':'▶ expand';
}
function toggleChat(){
  const p=$('chat-panel');
  const collapsed=p.classList.toggle('collapsed');
  $('chat-toggle').textContent=collapsed?'▶':'◀';
  $('chat-body').style.display=collapsed?'none':'flex';
  if(!collapsed)p.style.width=(currentViewState.chat_width_px||340)+'px';
  currentViewState.chat_collapsed=collapsed;
  saveViewState();
}

chatInput.addEventListener('keydown',e=>{
  if(e.key==='Enter'&&(chatInput.value.trim()||currentImgB64)){
    const v=chatInput.value;
    let h='<div class="msg user">'+marked.parse(v||'[Image]');
    if(currentImgB64)h+='<img src="data:'+currentImgMime+';base64,'+currentImgB64+'" class="img-preview">';
    appendChat(h+'</div>');
    send({type:'user_msg',text:v,image:currentImgB64,mime:currentImgMime,chat_mode:!engineMode});
    _setGenerating(true);
    chatInput.value='';currentImgB64=null;currentImgMime=null;fileInput.value='';attachIcon.classList.remove('has-file');
  }
});
fileInput.onchange=e=>{
  const f=e.target.files[0];if(!f)return;
  // 📎 button: .json only goes to Card Cruncher — images/screenshots always attach normally
  if(f.name.toLowerCase().endsWith('.json')){_handleCardFile(f);return;}
  const r=new FileReader();r.onload=ev=>{currentImgB64=ev.target.result.split(',')[1];currentImgMime=f.type;attachIcon.classList.add('has-file');};r.readAsDataURL(f);
};

/* ====== CARD CRUNCHER DRAG-AND-DROP ====== */
let _pendingCard=null;

function _isCardFile(f){
  if(!f)return false;
  const nm=f.name.toLowerCase();
  // .json always treated as potential card; .png only if small enough to be a card (< 5MB)
  if(nm.endsWith('.json'))return true;
  if(nm.endsWith('.png')&&f.size<5*1024*1024)return true;
  return false;
}

function _handleCardFile(f){
  _pendingCard=f;
  $('card-badge-name').textContent=f.name;
  $('card-badge').classList.add('visible');
  $('chat-input').placeholder='Press Enter to crunch '+f.name+' →';
  appendChat('<div class="tool">🃏 Card queued: <b>'+f.name+'</b> — press Enter to crunch it into a agent</div>');
}

function clearCardDrop(){
  _pendingCard=null;
  $('card-badge').classList.remove('visible');
  $('card-badge-name').textContent='';
  $('chat-input').placeholder='Talk to Spark... or drop a card 🃏';
}

function _sendCardToEngine(f){
  const r=new FileReader();
  r.onload=ev=>{
    const b64=ev.target.result.split(',')[1];
    send({type:'card_crunch',filename:f.name,data:b64});
    appendChat('<div class="tool">🃏 Sending <b>'+f.name+'</b> to Card Cruncher...</div>');
    _setGenerating(true);
    clearCardDrop();
  };
  r.readAsDataURL(f);
}

// Override Enter in chat input to fire card crunch if a card is pending
const _origChatKeydown=chatInput.onkeydown;
chatInput.addEventListener('keydown',e=>{
  if(e.key==='Enter'&&_pendingCard&&!chatInput.value.trim()){
    e.stopImmediatePropagation();
    _sendCardToEngine(_pendingCard);
    return;
  }
},{capture:true});

// Drag-and-drop on chat panel
const chatPanel=$('chat-panel'),dropOverlay=$('card-drop-overlay');
let _dragCounter=0;

chatPanel.addEventListener('dragenter',e=>{
  e.preventDefault();
  const items=[...e.dataTransfer.items];
  const hasCard=items.some(i=>i.kind==='file'&&(i.type==='application/json'||i.type==='image/png'||i.type===''));
  if(hasCard){_dragCounter++;dropOverlay.classList.add('active');}
});
chatPanel.addEventListener('dragover',e=>{e.preventDefault();e.dataTransfer.dropEffect='copy';});
chatPanel.addEventListener('dragleave',e=>{
  _dragCounter--;if(_dragCounter<=0){_dragCounter=0;dropOverlay.classList.remove('active');}
});
chatPanel.addEventListener('drop',e=>{
  e.preventDefault();_dragCounter=0;dropOverlay.classList.remove('active');
  const files=[...e.dataTransfer.files];
  const card=files.find(f=>_isCardFile(f));
  if(card){
    // If user holds Shift — send immediately; otherwise queue with badge
    if(e.shiftKey){_sendCardToEngine(card);}
    else{_handleCardFile(card);}
  }
});

/* ====== AGENT ====== */
function populateAgents(names){
  agentSelect.innerHTML=names.map(n=>'<option value="'+n+'">'+n+'</option>').join('');
  agentSelect.value='__OPERATOR_NAME__';
}
agentSelect.onchange=e=>send({type:'agent_change',agent:e.target.value});
modelSelect.onchange=e=>{
  const customModelInput = document.getElementById('custom-model-input');
  const model = normalizeModelId(e.target.value);
  if (model === 'custom') {
    customModelInput.style.display = 'inline-block';
    customModelInput.value = '';
    customModelInput.focus();
  } else {
    customModelInput.style.display = 'none';
    if (modelSelect.value !== model) modelSelect.value = model;
    requestBackendSelection(model);
  }
};

const customModelInput = document.getElementById('custom-model-input');
function handleCustomModelApply(val) {
  val = normalizeModelId(val);
  if (!val || val === '') return;
  const settingsModelEl = document.getElementById('settings-model');
  
  // See if option already exists
  let exists = false;
  for (let i = 0; i < modelSelect.options.length; i++) {
    if (modelSelect.options[i].value === val) {
      exists = true;
      break;
    }
  }
  
  if (!exists) {
    const opt = `<option value="${val}">${val}</option>`;
    const orGroup = modelSelect.querySelector('optgroup[label*="OpenRouter"]');
    const customOpt = orGroup ? orGroup.querySelector('option[value="custom"]') : null;
    if (customOpt) customOpt.insertAdjacentHTML('beforebegin', opt);
    else modelSelect.insertAdjacentHTML('beforeend', opt);
    
    if (settingsModelEl) {
      const sOrGroup = settingsModelEl.querySelector('optgroup[label*="OpenRouter"]');
      const sCustomOpt = sOrGroup ? sOrGroup.querySelector('option[value="custom"]') : null;
      if (sCustomOpt) sCustomOpt.insertAdjacentHTML('beforebegin', opt);
      else settingsModelEl.insertAdjacentHTML('beforeend', opt);
    }
  }
  
  modelSelect.value = val;
  if (settingsModelEl) settingsModelEl.value = val;

  requestBackendSelection(val);
}

customModelInput.addEventListener('keydown', e => {
  if (e.key === 'Enter') {
    handleCustomModelApply(customModelInput.value.trim());
    customModelInput.blur();
  }
});
customModelInput.addEventListener('blur', e => {
  if (customModelInput.value.trim() !== '') {
    handleCustomModelApply(customModelInput.value.trim());
  } else {
    customModelInput.style.display = 'none';
    modelSelect.selectedIndex = 0;
  }
});

const settingsModelEl = document.getElementById('settings-model');
const settingsCustomModelInput = document.getElementById('settings-custom-model-input');
if (settingsModelEl) {
  settingsModelEl.onchange=e=>{
    if (e.target.value === 'custom') {
      settingsCustomModelInput.style.display = 'inline-block';
      settingsCustomModelInput.value = '';
      settingsCustomModelInput.focus();
    } else {
      settingsCustomModelInput.style.display = 'none';
      if (modelSelect.value !== e.target.value) {
        modelSelect.value = e.target.value;
        modelSelect.dispatchEvent(new Event('change'));
      }
    }
  };
  
  settingsCustomModelInput.addEventListener('keydown', e => {
    if (e.key === 'Enter') {
      handleCustomModelApply(settingsCustomModelInput.value.trim());
      settingsCustomModelInput.blur();
    }
  });
  settingsCustomModelInput.addEventListener('blur', e => {
    if (settingsCustomModelInput.value.trim() !== '') {
      handleCustomModelApply(settingsCustomModelInput.value.trim());
    } else {
      settingsCustomModelInput.style.display = 'none';
      settingsModelEl.selectedIndex = 0;
    }
  });
}

/* ====== SEARCH ====== */
function toggleSearch(){
  const bar=$('search-bar');bar.classList.toggle('visible');
  if(bar.classList.contains('visible'))searchInput.focus();
  else{searchResults.classList.remove('visible');searchResults.innerHTML='';}
}
searchInput.addEventListener('keydown',e=>{
  if(e.key==='Enter'&&searchInput.value.trim()){send({type:'builder_cmd',cmd:'search_files',query:searchInput.value.trim()});}
  if(e.key==='Escape'){toggleSearch();}
});
function showSearchResults(results,query){
  let html='';
  Object.entries(results).forEach(([file,hits])=>{
    html+='<div class="sr-file">'+file+'</div>';
    hits.forEach(h=>{html+='<div class="sr-hit" onclick="openFile(\''+file.replace(/'/g,"\\'")+'\')"><span class="sr-ln">'+h.line+':</span>'+h.text.replace(new RegExp('('+query.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+')','gi'),'<b style=color:var(--yellow)>$1</b>')+'</div>';});
  });
  if(!html)html='<div style="padding:10px;color:var(--dim);">No results for "'+query+'"</div>';
  searchResults.innerHTML=html;
  searchResults.classList.add('visible');
}

/* ====== CONTEXT MENU ====== */
function showCtxMenu(ev,target){
  ctxTarget=target;
  ctxMenu.style.left=ev.clientX+'px';ctxMenu.style.top=ev.clientY+'px';ctxMenu.style.display='block';
}
document.addEventListener('click',()=>{ctxMenu.style.display='none';});

function ctxAction(action){
  if(!ctxTarget)return;
  if(action==='open')openFile(ctxTarget);
  else if(action==='delete'){send({type:'builder_cmd',cmd:'delete_path',path:ctxTarget});}
  else if(action==='rename'){
    const newName=prompt('Rename to:',ctxTarget);
    if(newName)send({type:'builder_cmd',cmd:'rename_path',old_path:ctxTarget,new_path:newName});
  }
  else if(action==='newfile'){
    const dir=ctxTarget.includes('.')?ctxTarget.split('/').slice(0,-1).join('/'):
      ctxTarget;
    const name=prompt('File name:');
    if(name)send({type:'builder_cmd',cmd:'create_file',path:(dir?dir+'/':'')+name});
  }
  else if(action==='newdir'){
    const dir=ctxTarget.includes('.')?ctxTarget.split('/').slice(0,-1).join('/'):
      ctxTarget;
    const name=prompt('Folder name:');
    if(name)send({type:'builder_cmd',cmd:'create_dir',path:(dir?dir+'/':'')+name});
  }
  else if(action==='run'){
    const ext=ctxTarget.split('.').pop();
    const lang=ext==='py'?'python':'julia';
    termPrint('▸ running '+ctxTarget,'info');
    send({type:'builder_cmd',cmd:'execute',code:'include("'+ctxTarget+'")',lang});
  }
  ctxMenu.style.display='none';
}
function promptNewFile(){if(webulaActiveMode!=='project')return;const n=prompt('New project file (e.g. src/main.py):');if(n)send({type:'builder_cmd',cmd:'create_file',path:n});}
function promptNewDir(){if(webulaActiveMode!=='project')return;const n=prompt('New project folder:');if(n)send({type:'builder_cmd',cmd:'create_dir',path:n});}

/* ====== RESIZERS ====== */
(function(){
  // Horizontal: editor / terminal
  const hRes=$('h-resizer'),termWrap=$('terminal-wrap');
  let sY,sH;
  hRes.addEventListener('mousedown',e=>{sY=e.clientY;sH=termWrap.offsetHeight;
    document.addEventListener('mousemove',onHMove);document.addEventListener('mouseup',onHUp);e.preventDefault();});
  function onHMove(e){termWrap.style.height=Math.max(60,sH+(sY-e.clientY))+'px';}
  function onHUp(){document.removeEventListener('mousemove',onHMove);document.removeEventListener('mouseup',onHUp);}

  // SIDEBAR RESIZER 2026-10-18
  // Resizing with Pointer Events supports mouse, stylus and touch. Keep the
  // central editor/graph usable and persist each width on release.
  const sbRes=$('sidebar-resizer'), sidebar=$('sidebar');
  const chatRes=$('chat-resizer'), chatPanel=$('chat-panel');
  const main=$('main');
  const MIN_CENTER=340, DIVIDERS=24;
  const limits = (side) => {
    const other=side==='left'?chatPanel:sidebar;
    const max=Math.min(side==='left'?580:Math.max(300,Math.round(main.clientWidth*.72)),
      main.clientWidth-other.getBoundingClientRect().width-MIN_CENTER-DIVIDERS);
    return {min:side==='left'?190:220,max:Math.max(side==='left'?190:220,max)};
  };
  const applyWidth = (side,w,save) => {
    const target=side==='left'?sidebar:chatPanel;
    const b=limits(side), width=Math.round(Math.max(b.min,Math.min(b.max,w)));
    target.style.width=width+'px';
    if(save){
      currentViewState[side==='left'?'sidebar_width_px':'chat_width_px']=width;
      saveViewState();
    }
    if(_currentCenterTab==='webula' && typeof webulaRender==='function' &&
       typeof webulaGraph!=='undefined' && webulaGraph){
      const stage=$('webula-graph-stage');
      if(stage && stage.clientWidth>0)webulaGraph.width(stage.clientWidth).height(stage.clientHeight);
    }
    return width;
  };
  function installPanelResizer(handle,side){
    handle.title=side==='left'?'Drag to resize Webula Explorer. Double-click to reset.':
                                'Drag to resize SparkByte chat. Double-click to reset.';
    handle.setAttribute('role','separator');
    handle.setAttribute('aria-orientation','vertical');
    handle.setAttribute('aria-label',side==='left'?'Resize Webula Explorer':'Resize SparkByte chat');
    handle.setAttribute('tabindex','0');
    const target=side==='left'?sidebar:chatPanel;
    const fallback=side==='left'?290:340;
    const resizeKey=side==='left'?'sidebar_width_px':'chat_width_px';
    let drag=null;
    const move=(e)=>{
      if(!drag || e.pointerId!==drag.id)return;
      const delta=e.clientX-drag.x;
      applyWidth(side,drag.width+(side==='left'?delta:-delta),false);
      e.preventDefault();
    };
    const end=(e)=>{
      if(!drag || e.pointerId!==drag.id)return;
      const w=target.getBoundingClientRect().width;
      drag=null;handle.classList.remove('dragging');
      document.body.classList.remove('panel-resizing');
      document.removeEventListener('pointermove',move);
      document.removeEventListener('pointerup',end);
      document.removeEventListener('pointercancel',end);
      applyWidth(side,w,true);
    };
    handle.addEventListener('pointerdown',e=>{
      if(e.button!==0 || _focusMode || target.classList.contains('collapsed'))return;
      drag={id:e.pointerId,x:e.clientX,width:target.getBoundingClientRect().width};
      handle.classList.add('dragging');
      document.body.classList.add('panel-resizing');
      document.addEventListener('pointermove',move,{passive:false});
      document.addEventListener('pointerup',end);
      document.addEventListener('pointercancel',end);
      e.preventDefault();
    });
    handle.addEventListener('keydown',e=>{
      if(e.key==='ArrowLeft'||e.key==='ArrowRight'){
        const sign=e.key==='ArrowRight'?1:-1;
        applyWidth(side,target.getBoundingClientRect().width+
          (side==='left'?sign:-sign)*(e.shiftKey?40:15),true);
        e.preventDefault();
      }else if(e.key==='Home'||e.key==='End'){
        const b=limits(side);
        applyWidth(side,e.key==='Home'?b.min:b.max,true);
        e.preventDefault();
      }
    });
    handle.addEventListener('dblclick',()=>applyWidth(side,fallback,true));
    // Apply persisted size on initial load (subject to current viewport).
    const remembered=Number(currentViewState[resizeKey]);
    if(Number.isFinite(remembered)&&remembered>0)applyWidth(side,remembered,false);
  }
  installPanelResizer(sbRes,'left');
  installPanelResizer(chatRes,'right');
})();

function toggleTerminalMaximize() {
  const center = $('center');
  const btn = $('term-maximize-btn');
  const tbBtn = $('terminal-toggle-btn');
  const isMax = center.classList.toggle('terminal-maximized');
  if (btn) btn.textContent = isMax ? '⤡' : '⤢';
  if (btn) btn.title = isMax ? 'Restore Split' : 'Maximize Terminal';
  if (tbBtn) {
    tbBtn.textContent = isMax ? '🖵 EDITOR' : '🖵 CONSOLE';
    tbBtn.style.background = isMax ? 'rgba(255,0,255,0.15)' : 'rgba(0,255,153,0.1)';
    tbBtn.style.borderColor = isMax ? 'rgba(255,0,255,0.35)' : 'rgba(0,255,153,0.3)';
    tbBtn.style.color = isMax ? 'var(--pink)' : 'var(--green)';
  }
}

/* ====== CLOCK ====== */
setInterval(()=>{const d=new Date();$('clock').textContent=d.toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'});},1000);

/* ====== KEYBOARD SHORTCUTS ====== */

document.addEventListener('keydown',e=>{
  if(e.ctrlKey&&e.key==='s'){e.preventDefault();saveCurrentFile();}
  if(e.ctrlKey&&e.shiftKey&&e.key==='F'){e.preventDefault();toggleSearch();searchInput.focus();}
  if(e.ctrlKey&&e.key==='`'){e.preventDefault();termInput.focus();}
  if(e.ctrlKey&&e.key==='b'){e.preventDefault();toggleChat();}
  if(e.ctrlKey&&e.key===','){e.preventDefault();openSettings();}
  if(e.key==='Escape'){closeSettings();closeHistory();}
});

/* ====== SETTINGS ====== */
function togglePasswordVisibility(id, btn){
  const el = document.getElementById(id);
  if(!el) return;
  if(el.type === 'password'){
    el.type = 'text';
    btn.textContent = '🔒';
    btn.title = 'Hide key';
  } else {
    el.type = 'password';
    btn.textContent = '👁';
    btn.title = 'Show key';
  }
}

function openSettings(tab){
  const ov=$('settings-overlay');
  ov.classList.add('visible');
  if($('settings-model')) $('settings-model').value=modelSelect.value;
  if($('settings-agent')) {
    $('settings-agent').innerHTML=agentSelect.innerHTML;
    $('settings-agent').value=agentSelect.value;
  }
  if($('settings-gear')) $('settings-gear').textContent=gearVal.textContent;
  if($('settings-modes')) $('settings-modes').textContent=modeVal.textContent;
  if($('settings-ws-status')) {
    $('settings-ws-status').textContent=ws&&ws.readyState===1?'Connected':'Disconnected';
    $('settings-ws-status').style.color=ws&&ws.readyState===1?'var(--green)':'#f44';
  }
  if(tab) switchSettingsTab(tab);
  else switchSettingsTab('models');
  window.EngineSettings.loadConfig();
  window.ModelCatalogManager.fetchCatalog();
  send({type:'builder_cmd',cmd:'get_settings'});
}
function closeSettings(){$('settings-overlay').classList.remove('visible');}
function saveSettings(){
  const key1 = $('settings-openrouter-key') ? $('settings-openrouter-key').value.trim() : '';
  const key2 = $('settings-openrouter-key-api') ? $('settings-openrouter-key-api').value.trim() : '';
  const openrouterKey = key1 || key2;
  const geminiKey   = $('settings-gemini-key') ? $('settings-gemini-key').value.trim() : '';
  const openaiKey   = $('settings-openai-key') ? $('settings-openai-key').value.trim() : '';
  const xaiKey      = $('settings-xai-key') ? $('settings-xai-key').value.trim() : '';
  const cerebrasKey = $('settings-cerebras-key') ? $('settings-cerebras-key').value.trim() : '';
  const githubToken = $('settings-github-token') ? $('settings-github-token').value.trim() : '';
  const ollamaUrl   = $('settings-ollama-url') ? $('settings-ollama-url').value.trim() : '';

  const model = $('settings-model').value;
  const agent = $('settings-agent').value;

  const requireConfirm = $('settings-require-confirm') ? $('settings-require-confirm').checked : false;
  const toolTimeout    = $('settings-tool-timeout') ? $('settings-tool-timeout').value.trim() : '';
  const apiTimeout     = $('settings-api-timeout') ? $('settings-api-timeout').value.trim() : '';
  const maxLoops       = $('settings-max-loops') ? $('settings-max-loops').value.trim() : '';

  const payload = {
    type: 'builder_cmd',
    cmd: 'save_settings',
    openrouter_key: openrouterKey,
    gemini_key:     geminiKey,
    openai_key:     openaiKey,
    xai_key:        xaiKey,
    cerebras_key:   cerebrasKey,
    github_token:   githubToken,
    ollama_url:     ollamaUrl,
    require_confirm: requireConfirm,
    tool_timeout:   toolTimeout,
    api_timeout:    apiTimeout,
    max_loops:      maxLoops,
  };
  send(payload);

  // Clear sensitive fields optimistically
  if($('settings-openrouter-key')) $('settings-openrouter-key').value='';
  if($('settings-openrouter-key-api')) $('settings-openrouter-key-api').value='';
  if($('settings-gemini-key')) $('settings-gemini-key').value='';
  if($('settings-openai-key')) $('settings-openai-key').value='';
  if($('settings-xai-key')) $('settings-xai-key').value='';
  if($('settings-cerebras-key')) $('settings-cerebras-key').value='';
  if($('settings-github-token')) $('settings-github-token').value='';

  // Apply model/agent changes
  if(model!==modelSelect.value){modelSelect.value=model;modelSelect.dispatchEvent(new Event('change'));}
  if(agent!==agentSelect.value){agentSelect.value=agent;agentSelect.dispatchEvent(new Event('change'));}
  closeSettings();
  termPrint('Settings saved.','info');
}

// Sync OpenRouter key inputs between System and API tabs
['settings-openrouter-key', 'settings-openrouter-key-api'].forEach(id => {
  const el = document.getElementById(id);
  if(el){
    el.addEventListener('input', e => {
      const otherId = id === 'settings-openrouter-key' ? 'settings-openrouter-key-api' : 'settings-openrouter-key';
      const otherEl = document.getElementById(otherId);
      if(otherEl && otherEl.value !== e.target.value) otherEl.value = e.target.value;
    });
  }
});

/* ====== APPEARANCE / BACKGROUND ENGINE ====== */
const COLOR_THEMES = {
  cyber:  [[0,255,120],[150,0,255],[0,100,255],[255,0,180],[0,220,255],[255,255,0]],
  fire:   [[255,60,0],[255,140,0],[255,0,60],[220,100,0],[255,200,0],[180,0,0]],
  ice:    [[0,180,255],[100,220,255],[60,100,255],[0,240,220],[180,220,255],[0,100,200]],
  void:   [[160,0,255],[255,0,200],[80,0,255],[200,0,255],[120,0,180],[255,0,140]],
  forest: [[0,255,60],[100,220,0],[0,180,30],[60,255,80],[0,140,60],[180,255,0]],
  mono:   [[220,220,220],[160,160,160],[200,200,200],[180,180,180],[240,240,240],[140,140,140]],
};

// Base orb templates (position/phase, re-colored per theme)
const ORB_TEMPLATES = [
  {x:0.15,y:0.25,r:270,a:0.17,vx:0.000012,vy:0.000008, phase:0},
  {x:0.75,y:0.15,r:230,a:0.15,vx:-0.000009,vy:0.000011,phase:1.2},
  {x:0.80,y:0.70,r:310,a:0.13,vx:-0.000007,vy:-0.000010,phase:2.4},
  {x:0.30,y:0.80,r:200,a:0.12,vx:0.000010,vy:-0.000009,phase:3.8},
  {x:0.55,y:0.45,r:170,a:0.10,vx:-0.000011,vy:0.000007,phase:5.1},
  {x:0.90,y:0.40,r:180,a:0.09,vx:0.000008,vy:0.000013, phase:0.7},
  {x:0.10,y:0.65,r:150,a:0.09,vx:-0.000013,vy:-0.000006,phase:4.2},
  {x:0.50,y:0.10,r:140,a:0.08,vx:0.000006,vy:0.000014, phase:2.9},
  {x:0.65,y:0.85,r:160,a:0.08,vx:-0.000010,vy:0.000008,phase:1.8},
];

// Speed multipliers
const SPEED_MULT = [0, 0.15, 0.4, 1.0, 2.5];

// Default appearance config
const AP_DEFAULTS = {style:'orbs',speed:1,count:5,intensity:5,theme:'cyber',scanlines:true,blur:16,opacity:7,fontsize:12};
let apConfig = Object.assign({}, AP_DEFAULTS);

function loadAppearanceConfig(){
  try{
    const saved = localStorage.getItem('sb_appearance');
    if(saved) Object.assign(apConfig, JSON.parse(saved));
  }catch(e){}
}

function saveAppearance(){
  // Read current slider values into apConfig
  apConfig.style     = $('ap-style').value;
  apConfig.speed     = parseInt($('ap-speed').value);
  apConfig.count     = parseInt($('ap-count').value);
  apConfig.intensity = parseInt($('ap-intensity').value);
  apConfig.scanlines = $('ap-scanlines').checked;
  apConfig.blur      = parseInt($('ap-blur').value);
  apConfig.opacity   = parseInt($('ap-opacity').value);
  apConfig.fontsize  = parseInt($('ap-fontsize').value);
  // theme stored by selectTheme()
  localStorage.setItem('sb_appearance', JSON.stringify(apConfig));
  termPrint('✦ Appearance saved.','info');
}

function resetAppearance(){
  apConfig = Object.assign({}, AP_DEFAULTS);
  syncAppearanceControls();
  applyAppearance();
}

function syncAppearanceControls(){
  $('ap-style').value = apConfig.style;
  $('ap-speed').value = apConfig.speed;
  $('ap-count').value = apConfig.count;
  $('ap-intensity').value = apConfig.intensity;
  $('ap-scanlines').checked = apConfig.scanlines;
  $('ap-blur').value = apConfig.blur;
  $('ap-opacity').value = apConfig.opacity;
  $('ap-fontsize').value = apConfig.fontsize;
  apSlider('ap-speed','ap-speed-val',['Frozen','Glacial','Slow','Medium','Fast']);
  apSlider('ap-count','ap-count-val');
  apSlider('ap-intensity','ap-intensity-val');
  apSlider('ap-blur','ap-blur-val',null,'px');
  apSlider('ap-opacity','ap-opacity-val');
  apSlider('ap-fontsize','ap-fontsize-val',null,'px');
  document.querySelectorAll('.ap-swatch').forEach(s=>{
    s.classList.toggle('selected', s.dataset.theme===apConfig.theme);
  });
}

function apSlider(id, valId, labels, suffix=''){
  const v = parseInt(document.getElementById(id).value);
  const el = document.getElementById(valId);
  if(labels) el.textContent = labels[v] || v;
  else el.textContent = v + suffix;
}

function selectTheme(theme){
  apConfig.theme = theme;
  document.querySelectorAll('.ap-swatch').forEach(s=>{
    s.classList.toggle('selected', s.dataset.theme===theme);
  });
  applyAppearance();
}

function applyAppearance(){
  // Read current slider state live
  apConfig.style     = $('ap-style').value;
  apConfig.speed     = parseInt($('ap-speed').value);
  apConfig.count     = parseInt($('ap-count').value);
  apConfig.intensity = parseInt($('ap-intensity').value);
  apConfig.scanlines = $('ap-scanlines').checked;
  apConfig.blur      = parseInt($('ap-blur').value);
  apConfig.opacity   = parseInt($('ap-opacity').value);
  apConfig.fontsize  = parseInt($('ap-fontsize').value);

  // Apply font size globally
  document.body.style.fontSize = apConfig.fontsize + 'px';

  // Apply panel blur via CSS variable
  document.documentElement.style.setProperty('--panel-blur', apConfig.blur + 'px');

  // Apply panel opacity (affects all glass panels via CSS var)
  const op = (apConfig.opacity / 10).toFixed(2);
  document.documentElement.style.setProperty('--panel-opacity', op);

  // Canvas picks up apConfig automatically on next frame
}

function switchSettingsTab(tab){
  if(tab === 'system') tab = 'models';
  if(tab === 'api') tab = 'providers';
  document.querySelectorAll('.sm-tab').forEach(t=>t.classList.remove('active'));
  document.querySelectorAll('.sm-panel').forEach(p=>p.classList.remove('active'));
  const t = document.getElementById('stab-'+tab);
  if(t) t.classList.add('active');
  const p = document.getElementById('spanel-'+tab);
  if(p) p.classList.add('active');
}

/* ── Live telemetry panel ── */
function _applyTelemetry(d){
  function _set(id,v){const el=$(id);if(el)el.textContent=v||'—';}
  function _bar(barId,valId,pct,label){
    const b=$(barId);if(b)b.style.width=Math.min(100,Math.round(pct*100))+'%';
    const v=$(valId);if(v)v.textContent=label;
  }
  _set('tl-gait', d.gait);
  _set('tl-rhythm', d.rhythm_mode);
  _set('tl-aperture', d.aperture_mode);
  _set('tl-behavior', d.behavior_state);
  _set('tl-loops', d.loop_count);
  _set('tl-elapsed', d.elapsed_ms ? (d.elapsed_ms/1000).toFixed(2)+'s' : '—');
  _bar('tl-drift-bar','tl-drift-val', d.drift_pressure || 0, (d.drift_pressure||0).toFixed(3));
  _bar('tl-stability-bar','tl-stability-val', d.stability_score||0, (d.stability_score||0).toFixed(3));
  _set('tl-last-tool', d.last_tool||'—');
  const msEl=$('tl-last-tool-ms');
  if(msEl) msEl.textContent = d.last_tool&&d.last_tool_ms ? (d.last_tool_ms/1000).toFixed(2)+'s' : '';
  _set('tl-agent-model', (d.agent||'—')+' · '+(d.model||'—'));
}

function _applyTokens(d){
  function _set(id,v){const el=$(id);if(el)el.textContent=v;}
  function _fmt(n){ n=n||0; return n>=1000 ? (n/1000).toFixed(n>=100000?0:1)+'k' : String(n); }
  _set('tl-tokens-total', _fmt(d.session_total));
  _set('tl-tokens-breakdown',
       'prompt '+_fmt(d.session_prompt)+' · completion '+_fmt(d.session_completion)+' · '+(d.calls||0)+' calls');
  _set('tl-tokens-last',
       'last turn: '+(d.last_total||0)+' ('+(d.last_prompt||0)+' + '+(d.last_completion||0)+')');
}

// ── Canvas BG renderer ──
(function(){
  const canvas = document.getElementById('bg-canvas');
  const ctx = canvas.getContext('2d');
  let W, H, t = 0;
  function resize(){ W = canvas.width = window.innerWidth; H = canvas.height = window.innerHeight; }
  window.addEventListener('resize', resize);
  resize();

  function buildOrbs(){
    const colors = COLOR_THEMES[apConfig.theme] || COLOR_THEMES.cyber;
    const n = apConfig.count;
    return ORB_TEMPLATES.slice(0, n).map((tpl, i) => ({
      ...tpl,
      cr: colors[i % colors.length],
    }));
  }

  function drawOrbs(orbs, speedMult, intensityScale){
    for(const o of orbs){
      const px = (o.x + Math.sin(t * o.vx * speedMult * 1000 + o.phase) * 0.18) * W;
      const py = (o.y + Math.cos(t * o.vy * speedMult * 1000 + o.phase * 0.7) * 0.15) * H;
      const alpha = Math.min(1, o.a * intensityScale);
      const grad = ctx.createRadialGradient(px,py,0, px,py, o.r);
      const [r,g,b] = o.cr;
      grad.addColorStop(0, `rgba(${r},${g},${b},${alpha.toFixed(3)})`);
      grad.addColorStop(0.5, `rgba(${r},${g},${b},${(alpha*0.35).toFixed(3)})`);
      grad.addColorStop(1, `rgba(${r},${g},${b},0)`);
      ctx.fillStyle = grad;
      ctx.beginPath(); ctx.arc(px,py, o.r, 0, Math.PI*2); ctx.fill();
    }
  }

  function drawNebula(orbs, speedMult, intensityScale){
    // Nebula: many overlapping large soft gradients
    for(const o of orbs){
      const px = (o.x + Math.sin(t * o.vx * speedMult * 800 + o.phase) * 0.30) * W;
      const py = (o.y + Math.cos(t * o.vy * speedMult * 800 + o.phase) * 0.25) * H;
      const alpha = Math.min(1, o.a * intensityScale * 0.8);
      const grad = ctx.createRadialGradient(px,py,0, px,py, o.r * 1.8);
      const [r,g,b] = o.cr;
      grad.addColorStop(0, `rgba(${r},${g},${b},${alpha.toFixed(3)})`);
      grad.addColorStop(0.3, `rgba(${r},${g},${b},${(alpha*0.5).toFixed(3)})`);
      grad.addColorStop(1, `rgba(${r},${g},${b},0)`);
      ctx.fillStyle = grad;
      ctx.beginPath(); ctx.arc(px,py, o.r*1.8, 0, Math.PI*2); ctx.fill();
    }
  }

  // Particles pool — persistent across frames
  let particles = [];
  function ensureParticles(n, colors){
    while(particles.length < n){
      const c = colors[Math.floor(Math.random()*colors.length)];
      particles.push({
        x: Math.random()*W, y: Math.random()*H,
        vx:(Math.random()-0.5)*0.3, vy:(Math.random()-0.5)*0.3,
        r: Math.random()*2+0.5,
        a: Math.random()*0.5+0.1,
        cr: c,
      });
    }
    particles.length = n;
  }

  function drawParticles(intensityScale, speedMult){
    const colors = COLOR_THEMES[apConfig.theme] || COLOR_THEMES.cyber;
    const n = apConfig.count * 30;
    ensureParticles(n, colors);
    for(const p of particles){
      p.x += p.vx * speedMult;
      p.y += p.vy * speedMult;
      if(p.x<0)p.x=W; if(p.x>W)p.x=0;
      if(p.y<0)p.y=H; if(p.y>H)p.y=0;
      const [r,g,b] = p.cr;
      ctx.fillStyle = `rgba(${r},${g},${b},${Math.min(1,p.a*intensityScale)})`;
      ctx.beginPath(); ctx.arc(p.x,p.y,p.r,0,Math.PI*2); ctx.fill();
    }
  }

  // Pulse mode: concentric rings expanding from center orb positions
  function drawPulse(orbs, speedMult, intensityScale){
    for(const o of orbs){
      const px = o.x * W;
      const py = o.y * H;
      const [r,g,b] = o.cr;
      for(let k=0;k<3;k++){
        const phase = ((t * speedMult * 0.5 + k*120) % 360) / 360;
        const radius = phase * Math.max(W,H) * 0.5;
        const alpha = (1 - phase) * o.a * intensityScale;
        if(alpha<0.005) continue;
        ctx.strokeStyle = `rgba(${r},${g},${b},${alpha.toFixed(3)})`;
        ctx.lineWidth = 1.5;
        ctx.beginPath(); ctx.arc(px,py,radius,0,Math.PI*2); ctx.stroke();
      }
    }
  }

  function draw(){
    t++;
    const speedMult = SPEED_MULT[apConfig.speed] || 0.4;
    const intensityScale = apConfig.intensity / 5;
    const style = apConfig.style;

    ctx.clearRect(0,0,W,H);
    ctx.fillStyle = '#060610'; ctx.fillRect(0,0,W,H);

    if(style !== 'off'){
      const orbs = buildOrbs();
      if(style==='orbs')      drawOrbs(orbs, speedMult, intensityScale);
      else if(style==='nebula')  drawNebula(orbs, speedMult, intensityScale);
      else if(style==='particles') drawParticles(intensityScale, speedMult);
      else if(style==='pulse')   drawPulse(orbs, speedMult, intensityScale);
    }

    if(apConfig.scanlines){
      ctx.fillStyle='rgba(0,0,0,0.055)';
      for(let y=0;y<H;y+=4){ctx.fillRect(0,y,W,2);}
    }

    requestAnimationFrame(draw);
  }

  loadAppearanceConfig();
  syncAppearanceControls();
  applyAppearance();
  draw();
})();

/* ====== FOCUS MODE ====== */
let _focusMode = false;
function toggleFocusMode(on){
  if(!_focusMode && _webulaFullView)exitWebulaFullView(false);
  _focusMode = (on !== undefined) ? on : !_focusMode;
  const main = $('main'), sidebar = $('sidebar'), center = document.getElementById('center');
  const sbRes = $('sidebar-resizer'), chatRes = $('chat-resizer');
  const chatPanel = $('chat-panel'), btn = $('focus-btn');
  if(_focusMode){
    sidebar.style.display='none';
    center && (center.style.display='none');
    sbRes && (sbRes.style.display='none');
    chatRes && (chatRes.style.display='none');
    chatPanel.style.width='100%'; chatPanel.style.minWidth='100%';
    chatPanel.classList.remove('collapsed');
    if(btn){btn.textContent='◈ EXIT FOCUS'; btn.style.background='rgba(0,200,255,0.22)';}
  } else {
    sidebar.style.display='';
    center && (center.style.display='');
    sbRes && (sbRes.style.display='');
    chatRes && (chatRes.style.display='');
    chatPanel.style.width=(currentViewState.chat_width_px||340)+'px'; chatPanel.style.minWidth='';
    if(btn){btn.textContent='◈ FOCUS'; btn.style.background='rgba(0,200,255,0.1)';}
  }
}
// Auto focus mode on mobile
(function(){
  const isMobile = /Mobi|Android|iPhone|iPad/i.test(navigator.userAgent) || window.innerWidth < 768;
  if(isMobile) toggleFocusMode(true);
  window.addEventListener('resize',()=>{ if(window.innerWidth<768 && !_focusMode) toggleFocusMode(true); });
})();

/* ====== RELAUNCH ====== */
function relaunchServer(){
  if(!confirm('Relaunch SparkByte server? The UI will reconnect automatically.')) return;
  termPrint('⟳ Sending relaunch signal…','warn');
  if(ws && ws.readyState===WebSocket.OPEN){
    ws.send(JSON.stringify({type:'restart_server'}));
  } else {
    termPrint('⚠ Not connected — start the server manually.','error');
  }
}

/* ====== FILE VIEWER LOGIC ====== */
function activateFilesTab(){
  deactivateForgeTab();
  fileViewerActive = true;
  // Hide other panes
  $('editor-wrap').classList.add('hidden');
  $('terminal-wrap').classList.add('hidden');
  $('chat-panel').classList.add('hidden');
  // Show sidebar as main view
  $('sidebar').classList.remove('hidden');
  renderTabs();
}
function hideFileViewer(){
  if(!fileViewerActive) return;
  fileViewerActive = false;
  $('sidebar').classList.add('hidden');
  $('editor-wrap').classList.remove('hidden');
  $('terminal-wrap').classList.remove('hidden');
  $('chat-panel').classList.remove('hidden');
  renderTabs();
}

/* ====== BOOT ====== */
loadViewState();
applyRestoredViewState();
// Always greet the operator with the 3D source map in the center pane.
switchCenterTab('webula', false);
if(location.pathname==='/workspace'){
 const sb=$('sidebar');
 sb.classList.remove('hidden');sb.classList.add('active');
 const remembered=Number(currentViewState.sidebar_width_px);
 sb.style.width=(Number.isFinite(remembered)&&remembered>=190?remembered:290)+'px';
 currentViewState.sidebar_visible=true;
 switchCenterTab('webula',false);
}
// Project workspace is the default, engine internals require explicit selection.
loadFileTree();
new ResizeObserver(entries=>{
  for(const item of entries){
    const panel=$('webula-panel');
    if(panel)panel.style.setProperty('--webula-toolbar-height',Math.ceil(item.target.getBoundingClientRect().height)+'px');
  }
}).observe($('webula-graph-bar'));
window.EngineSettings.loadConfig();
window.ModelCatalogManager.fetchCatalog();
connect();
termPrint('⚡ JL_OS SparkByte Terminal','info');
termPrint('Type commands, or use the file explorer. Ctrl+S save, Ctrl+` terminal, Ctrl+B toggle chat.','info');

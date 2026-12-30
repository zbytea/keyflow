'use strict';
const $ = id => document.getElementById(id);
const panel = document.documentElement.hasAttribute('data-panel');
const home = document.documentElement.hasAttribute('data-home');
let attached=false, resumePanel=false;
const paths = {
  replay:'M3 10a9 9 0 1 1 1 7M3 4v6h6', pause:'M8 5v14M16 5v14',
  play:'M6 4l13 8-13 8z', skip:'M5 5l11 7-11 7zM19 5v14',
  close:'M6 6l12 12M18 6L6 18', expand:'M4 10V4h6M20 14v6h-6M4 4l6 6m4 4 6 6'
};
function icon(id, name=id) {
  $(id).innerHTML='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2" aria-hidden="true"><path d="'+paths[name]+'"/></svg>';
}
for (const id of ['close','expand','pause','skip','replay']) icon(id);
const el=(tag,css,text)=>{
  const e=document.createElement(tag);
  e.className=css; e.textContent=text;
  return e;
};
const segmenter = new Intl.Segmenter(undefined,{granularity:'grapheme'});
const tokens=/(#.*|\/\/.*)|("[^"]*"|'[^']*')|\b(import|from|as|class|def|func|function|const|let|var|if|else|try|except|catch|throw|return|for|in|while|true|false|async|await|struct|private|public|export|new)\b|\b(\d+(?:\.\d+)?)\b|\b([\w$]+)(?=\(|\.)/g;
function highlight(node,text){
  let at=0;
  node.replaceChildren();
  for (const m of text.matchAll(tokens)) {
    node.append(text.slice(at,m.index),el('span',['comment','str','kw','val','func'][m.slice(1).findIndex(Boolean)],m[0]));
    at=m.index+m[0].length;
  }
  node.append(text.slice(at));
}

let session, demo, opened=false, watching=false, paused=false, full=false, canExpand=false;
let current, changes=[], queue=[], steps=[], pos=0, total=0, frame, delayed, latest=0, received=0;
let epoch=0, pollTimer, last=0, fraction=0, readThrough=0;
function message(text='',success=false){
  $('msg').textContent=text;
  $('msg').classList.toggle('success',success);
  $('msg').hidden=!text;
}
function status(text){ $('status').textContent=text; $('status').className=text==='Watching'?'live':'' }
function controls(){
  $('picker').hidden=!home||opened;
  $('panel').hidden=$('close').hidden=!opened;
  $('expand').hidden=panel||!opened||!canExpand;
  $('sample').hidden=!panel||!watching||!demo||changes.length>0;
  $('open').hidden=home||opened||!session;
  $('floatCard').hidden=panel||opened||!session;
  $('demo').hidden=opened||!demo;
  $('skip').disabled=!current || (pos===total && !queue.length);
  $('replay').disabled=!current;
  $('pause').disabled=!watching && (!current || pos===total);
  $('pause').title=paused?'Play':'Pause';
  $('pause').setAttribute('aria-label',$('pause').title);
  icon('pause',paused?'play':'pause');
  $('files').disabled=!changes.length;
  $('files').textContent=$('history').hidden?'History'+(changes.length?' · '+changes.length:''):'Back';
  $('read').hidden=!watching || (!queue.length && pos===total && latest<=Math.max(readThrough,received));
}
function stopFrame(){
  cancelAnimationFrame(frame); clearTimeout(delayed);
  $('lines').classList.remove('typing');
}
function draw(){
  let cursor, focus;
  for(const row of steps){
    const visible=pos>=row.start;
    row.node.hidden=!visible;
    if(!visible) continue;
    const n=Math.min(row.length,pos-row.start);
    if(row.shown!==n){
      row.shown=n;
      const text=row.parts?row.parts.slice(0,row.prefix+n).join(''):row.text;
      if(row.kind==='removed') row.code.textContent=text;
      else highlight(row.code,text);
    }
    row.code.classList.remove('cursor');
    row.node.classList.remove('active');
    if(row.length>0){ focus=row; cursor=row.parts?row.code:null }
  }
  if(cursor) cursor.classList.add('cursor');
  if(focus && pos<total) focus.node.classList.add('active');
  $('lines').classList.toggle('typing',!paused&&pos<total);
  $('progress').style.width=(100*pos/Math.max(total,1))+'%';
  if(focus && $('history').hidden){
    const box=$('stage'),bottom=focus.node.offsetTop+focus.node.offsetHeight+15;
    if(bottom>box.scrollTop+box.clientHeight) box.scrollTop=bottom-box.clientHeight;
    if(cursor) box.scrollLeft=Math.max(0,cursor.offsetWidth-box.clientWidth+88);
  }
}
function next(){
  if(!paused && queue.length) play(queue.shift());
  else controls();
}
function tick(now){
  fraction+=Math.min(100,now-last)/1000*Math.max(55,total/7)*Number($('rate').value);
  last=now;
  if(fraction>=1){
    pos=Math.min(total,pos+Math.floor(fraction));
    fraction%=1; draw();
  }
  if(pos<total) frame=requestAnimationFrame(tick);
  else { controls(); delayed=setTimeout(next,320) }
}
function resume(){
  stopFrame();
  if(paused) return;
  if(pos===total) return next();
  last=performance.now(); frame=requestAnimationFrame(tick);
}
function play(edit,finished=false){
  stopFrame();
  current=edit; total=0; fraction=0;
  $('history').hidden=true;
  $('history').replaceChildren();
  $('stage').scrollTop=$('stage').scrollLeft=0;
  $('filename').textContent=edit.path; $('filename').title=edit.path;
  $('info').textContent=[edit.label,edit.clipped?'Truncated':''].filter(Boolean).join(' · ');
  $('adds').textContent=edit.label?'':'+'+edit.plus;
  $('subs').textContent=edit.label?'':'−'+edit.minus;
  $('idle').hidden=true; $('lines').hidden=false; $('lines').replaceChildren();
  steps=edit.rows.map(row=>{
    const node=el('div','row '+row.kind,''),code=el('code','','');
    const sign=row.kind==='added'?'+':row.kind==='removed'?'−':'';
    node.append(el('span','no',row.n),el('span','sign',sign),code); $('lines').append(node);
    const parts=['added','snapshot'].includes(row.kind)?Array.from(segmenter.segment(row.text),s=>s.segment):null;
    const start=total, length=parts?Math.max(1,parts.length-row.prefix):row.kind==='removed'?4:0;
    total+=length;
    return {...row,node,code,parts,start,length};
  });
  if(!total) total=1;
  pos=finished?total:0;
  draw(); controls();
  if(!finished) resume();
}
$('pause').onclick=()=>{paused=!paused; stopFrame(); controls(); if(!paused)resume()};
$('replay').onclick=()=>{paused=false;play(current)};
$('skip').onclick=()=>{stopFrame(); pos=total; draw(); next()};
$('read').onclick=()=>{
  queue=[]; readThrough=latest;
  if(changes.length)play(changes[0],true);
  controls();
};
function listHistory(){
  const list=$('history');
  list.replaceChildren();
  for(const edit of changes){
    const item=el('button','','');
    item.append(el('span','',edit.path),el('small','',edit.label||'+'+edit.plus+' −'+edit.minus));
    item.onclick=()=>{paused=false;play(edit)};
    list.append(item);
  }
}
$('files').onclick=()=>{
  const list=$('history'); list.hidden=!list.hidden;
  $('lines').hidden=!list.hidden || !current;
  $('idle').hidden=!list.hidden || !!current;
  if(!list.hidden){
    stopFrame();
    $('stage').scrollTop=$('stage').scrollLeft=0;
    listHistory();
  }else resume();
  controls();
};

// MCP Apps JSON-RPC. Only accept messages from this iframe's parent.
let serial=0;
const pending=new Map();
function send(msg){window.parent.postMessage({jsonrpc:'2.0',...msg},'*')}
function request(method,params){
  return new Promise((resolve,reject)=>{
    const id=++serial;
    const timer=setTimeout(()=>{pending.delete(id);reject(Error('Keyflow lost contact with Codex. Reopen the player.'))},6500);
    pending.set(id,{resolve,reject,timer});send({method,params,id});
  });
}
function context(ctx){
  if(!ctx)return;
  if(ctx.theme)document.documentElement.dataset.theme=ctx.theme;
  if(ctx.availableDisplayModes)canExpand=ctx.availableDisplayModes.includes('fullscreen');
  if(ctx.displayMode){full=ctx.displayMode==='fullscreen';document.documentElement.dataset.mode=ctx.displayMode}
  $('expand').title=full?'Exit fullscreen':'Expand';
  controls();
}
let catalog=[];
function renderProjects(){
  const filter=$('filter').value.trim().toLowerCase();
  const list=$('projects');
  list.replaceChildren();
  for(const {name,path} of catalog){
    if(!(name+' '+path).toLowerCase().includes(filter))continue;
    const item=el('button','',''),label=el('span','',name);
    label.append(el('small','',path));
    item.title=path;
    item.append(label);
    item.onclick=()=>launch('keyflow_float',{path});
    list.append(item);
  }
  if(!list.childElementCount)list.append(el('p','',catalog.length?'No matching projects.':'No local projects found. Add one in Codex and refresh, or play the demo.'));
}
async function launch(name,args={}){
  if($('refresh').disabled||opened)return;
  const token=epoch;
  function busy(value){
    for(const id of ['refresh','demo','open','floatHome','floatCard'])$(id).disabled=value;
    $('projects').inert=value;
  }
  busy(true);
  message();
  try{
    const res=await request('tools/call',{name,arguments:args});
    if(token!==epoch)return;
    if(!res||res.isError)throw Error(res?.content?.[0]?.text||'Could not reach Keyflow.');
    if(name==='keyflow_float'){
      message(home?'Floating window opened. Select a chat in the sidebar to keep working.':'Floating window opened.',true);
      return;
    }
    if(!Array.isArray(res._meta?.projects))throw Error('Could not load projects.');
    catalog=res._meta.projects;
    renderProjects();
  }catch(e){if(token===epoch)message(e.message)}
  finally{busy(false)}
}
$('filter').oninput=renderProjects;
$('refresh').onclick=()=>launch('keyflow_projects');
$('floatHome').onclick=$('floatCard').onclick=()=>launch('keyflow_float');
function attach(meta){
  if(!meta?.demo || opened || (panel && attached))return;
  attached=true;
  session=meta.session; demo=meta.demo;
  if(home){
    $('floatHome').disabled=false;
    catalog=meta.projects||[];
    renderProjects();controls();return;
  }
  if(!panel)$('open').classList.remove('primary');
  $('project').textContent=meta.project||'Show your work.';
  $('project').title=meta.path||'Play a NumPy example';
  $('open').title=meta.path?'Watch '+meta.path:'';
  controls();
  if(panel){
    if(!session){message(meta.notice||'Select a local project first.');return}
    if(document.hidden)resumePanel=true;
    else $('open').click();
  }else if(!session)$('demo').click();
}
window.addEventListener('message',event=>{
  if(event.source!==window.parent || window.parent===window)return;
  const m=event.data;
  if(m?.jsonrpc!=='2.0')return;
  const job=pending.get(m.id);
  if(job && !m.method){
    clearTimeout(job.timer);pending.delete(m.id);
    if(m.error)job.reject(Error(m.error.message));else job.resolve(m.result);
  } else if(m.method==='ui/notifications/tool-result')attach(m.params?._meta);
  else if(m.method==='ui/notifications/host-context-changed')context(m.params);
  else if(m.method==='ui/resource-teardown'){resumePanel=false;closePanel();send({id:m.id,result:{}})}
});
async function sync(action){
  const args={session,action,after:received};
  const res=await request('tools/call',{name:'player_sync',arguments:args});
  if(res?.isError || !res?._meta)throw Error(res?.content?.[0]?.text||'Could not reach the watcher.');
  return res._meta;
}
async function pump(token,action){
  try{
    const data=await sync(action);
    if(token!==epoch)return;
    if(!data.active)throw Error('Watching stopped. Click Open to reconnect.');
    status(data.status);
    latest=data.latest;
    for(const item of data.events){
      if(item.id<=received)continue;
      received=item.id; changes.unshift(item);
      if(changes.length>64) changes.pop();
      if(item.id<=readThrough) {
        if(item.id===readThrough && $('history').hidden)play(item,true);
        continue;
      }
      if(!paused && (pos===total || current?.id===0) && !queue.length && $('history').hidden)play(item);
      else {queue.push(item);if(queue.length>64)queue.shift()}
    }
    if(data.events.length && !$('history').hidden)listHistory();
    controls();
    pollTimer=setTimeout(()=>pump(token,'poll'),latest>received?120:900);
  }catch(e){if(token===epoch){closePanel(); message(e.message)}}
}
function closePanel(){
  ++epoch; stopFrame(); clearTimeout(pollTimer);
  if(watching)sync('close').catch(()=>{});
  if(home&&!resumePanel){
    session=null;
    $('project').textContent='Show your work.';
    $('project').title='';
  }
  opened=watching=paused=false;
  queue=[]; changes=[]; current=null; steps=[]; readThrough=received=latest=total=pos=0;
  $('history').hidden=$('lines').hidden=true;
  $('history').replaceChildren();$('lines').replaceChildren();
  $('idle').hidden=false;$('filename').textContent='Waiting for changes';$('filename').title='';
  $('adds').textContent=$('subs').textContent=$('info').textContent='';
  $('progress').style.width='0%'; status(''); controls();
}
$('demo').onclick=()=>{message(); opened=true;status('Demo');play(demo)};
$('sample').onclick=()=>{paused=false;play(demo)};
$('open').onclick=()=>{message(); opened=watching=true; status('Starting');controls();pump(++epoch,'start')};
$('close').onclick=()=>{resumePanel=false;closePanel(); if(full&&!panel)$('expand').click()};
$('expand').onclick=async()=>{
  try{context(await request('ui/request-display-mode',{mode:full?'inline':'fullscreen'}))}
  catch(e){message(e.message)}
};
window.addEventListener('pagehide',()=>{resumePanel=false;closePanel()});
document.addEventListener('visibilitychange',()=>{
  if(!panel)return;
  if(document.hidden && watching){resumePanel=true;closePanel()}
  else if(!document.hidden && resumePanel){resumePanel=false;$('open').click()}
});
controls();
if(window.parent!==window){
  request('ui/initialize',{protocolVersion:'2026-01-26',appInfo:{name:'Keyflow',version:'0.4.0'},appCapabilities:{}})
    .then(r=>{
      context(r.hostContext);
      send({method:'ui/notifications/initialized',params:{}});
      if(!panel)new ResizeObserver(()=>send({method:'ui/notifications/size-changed',params:{height:$('card').offsetHeight}})).observe($('card'));
    }).catch(e=>message(e.message));
}

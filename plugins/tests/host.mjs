// Run from the repository root with a disposable CODEX_HOME.
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import assert from 'node:assert/strict';
import {resolve} from 'node:path';
assert.equal(process.env.CODEX_HOME,resolve('.build/plugin-home'));
const host=spawn('codex',['app-server'],{stdio:['pipe','pipe','inherit']});
const requests=new Map();
let n=0;
const send=data=>host.stdin.write(JSON.stringify(data)+'\n');
createInterface({input:host.stdout}).on('line',line=>{
  const msg=JSON.parse(line);
  if(msg.method && msg.id!=null){
    console.warn('Unexpected request',msg.method);
    return send({jsonrpc:'2.0',id:msg.id,error:{code:-32601,message:'Unsupported'}});
  }
  requests.get(msg.id)?.(msg);
});
function call(method,params){
  return new Promise((ok,bad)=>{
    const id=++n;
    const timeout=setTimeout(()=>bad(Error('Timed out: '+method)),20000);
    requests.set(id,msg=>{
      clearTimeout(timeout);requests.delete(id);
      if(msg.error)bad(Error(JSON.stringify(msg.error)));else ok(msg.result);
    });
    send({jsonrpc:'2.0',id,method,params});
  });
}
try{
  await call('initialize',{clientInfo:{name:'keyflow-test',version:'0.1.0'},capabilities:{experimentalApi:true}});
  send({jsonrpc:'2.0',method:'initialized'});
  const skills=await call('skills/list',{cwds:[process.cwd()],forceReload:true});
  const skill=skills.data[0].skills.find(s=>s.pluginId==='keyflow@keyflow-local');
  console.log('Skill',skill?.name,skill?.enabled);
  assert(skill?.enabled);
  const cwd=resolve('Tests');
  const {thread}=await call('thread/start',{cwd,ephemeral:true});
  const threadId=thread.id,server='keyflow';
  const status=await call('mcpServerStatus/list',{threadId,serverName:server});
  const item=status.data.find(s=>s.name===server);
  console.log('Server',item?.pluginId,item?.runtimeStatus,Object.keys(item?.tools||{}));
  assert(item?.tools?.open_player);
  const panel=item.tools.keyflow_panel;
  assert.deepEqual(panel._meta['openai/ui'].entrypoints,[{type:'thread'}]);
  const tab=await call('mcpServer/resource/read',{threadId,server,uri:panel._meta.ui.resourceUri});
  assert(tab.contents[0].text.includes('<html lang="en" data-panel>'));
  const launch=await call('mcpServer/tool/call',{threadId,server,tool:'keyflow_panel',arguments:{}});
  assert.equal(launch._meta.path,cwd);
  assert(launch._meta.threadPanel);
  console.log('PASS: Codex exposes the thread entrypoint with the correct chat directory.');
  const uri=item.tools.open_player._meta.ui.resourceUri;
  const ui=await call('mcpServer/resource/read',{threadId,server,uri});
  assert(ui.contents[0].text.includes('ui/initialize'));
  const result=await call('mcpServer/tool/call',{threadId,server,tool:'open_player',arguments:{directory:process.cwd()}});
  assert(result._meta?.session);
  const sync=action=>call('mcpServer/tool/call',{threadId,server,tool:'player_sync',arguments:{session:result._meta.session,action}});
  assert.equal((await sync('poll'))._meta.active,false);
  console.log('PASS: local Codex loaded the plugin, UI and both tools. The player starts closed.');
}finally{host.stdin.end();host.kill()}

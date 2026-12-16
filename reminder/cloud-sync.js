/* R10: durable, account-scoped outbox. Imports never overwrite cloud records. */
class ReminderCloud {
 constructor(storage,uid,legacy,zone){
  this.storage=storage;this.key='wbb-reminder-cloud-v1:'+uid;this.zone=zone;
  this.state=JSON.parse(storage.getItem(this.key)||'null')||{records:{},pending:{},imports:legacy,conflicts:[]};
  this.persist();
 }
 persist(){this.storage.setItem(this.key,JSON.stringify(this.state))}
 visible(){const map=new Map(this.state.imports.map(r=>[r.id,r]));for(const r of Object.values(this.state.records)){if(r.deleted)map.delete(r.id);else map.set(r.id,r.item)}for(const m of Object.values(this.state.pending)){if(m.deleted)map.delete(m.id);else map.set(m.id,m.item)}return JSON.parse(JSON.stringify([...map.values()]))}
 capture(rows){
  const before=new Map(this.visible().map(r=>[r.id,r])),after=new Map(rows.map(r=>[r.id,r]));
  for(const [id,item] of after){if(JSON.stringify(before.get(id))!==JSON.stringify(item))this.change(id,item,false)}
  for(const [id,item] of before){if(!after.has(id))this.change(id,item,true)}
  for(const m of Object.values(this.state.pending)){const parent=m.item.parentId;if(parent&&this.state.pending[parent])m.dependsOn=this.state.pending[parent].opId}
  this.persist();
 }
 change(id,item,deleted){
  const prev=this.state.pending[id];
  this.state.pending[id]={id,item:{...item,zone:item.zone||this.zone},deleted,base:prev?.base??this.state.records[id]?.version??(this.state.imports.some(r=>r.id===id)?1:0),opId:crypto.randomUUID()};
 }
 async sync(api){
  const imports=this.state.imports.slice(0,200),changes=Object.values(this.state.pending).slice(0,200);
  const result=await api('cloud',{imports,changes,zone:this.zone});
  if(!Array.isArray(result.rows))throw Error('Invalid cloud response');
  const remote=Object.fromEntries(result.rows.map(r=>[r.id,r]));
  const rejected=new Set(result.conflicts||[]);
  for(const sent of changes){
   const current=this.state.pending[sent.id];if(!current)continue;
   if(rejected.has(sent.id)){
    // Keep the full conflicting edit for recovery; show the authoritative state.
    this.state.conflicts.push({change:sent,at:new Date().toISOString()});
    if(current.opId===sent.opId)delete this.state.pending[sent.id];
    else current.base=remote[sent.id]?.version||0;
   }else if(current.opId===sent.opId)delete this.state.pending[sent.id];
   else current.base=remote[sent.id]?.version||0;
  }
  this.state.imports=this.state.imports.filter(r=>!imports.some(i=>i.id===r.id));
  this.state.records=remote;this.persist();return {conflicts:rejected.size,pending:this.state.imports.length+Object.keys(this.state.pending).length};
 }
}
if(typeof module!=='undefined')module.exports=ReminderCloud;

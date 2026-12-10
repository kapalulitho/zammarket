import {workPageKinds} from './workSystems.js';
const kindPages=Object.fromEntries(Object.entries(workPageKinds).map(([page,kind])=>[kind,page]));
export function historyItem(type,row,userId){
 if(!userId)return null;const config={shopping:['Order Centre','buyer_id','seller_id'],food:['Food Operations','customer_id','merchant_id'],delivery:['Delivery Operations','customer_id','courier_id'],stay:['Accommodation Operations','guest_id','host_id'],event:['Event Operations','buyer_id','organiser_id'],work:[kindPages[row.kind],'requester_id','provider_id']}[type];
 if(!config||!config[0]||![row[config[1]],row[config[2]]].includes(userId))return null;
 return {id:row.id,type:type==='work'?row.kind:type,page:config[0],title:row.title_snapshot||(type==='delivery'?[row.pickup_area,row.destination_area].filter(Boolean).join(' → '):config[0]+' '+row.id.slice(0,8)),state:row.state,role:row[config[2]]===userId?'provider':'customer',created_at:row.created_at};
}
export function filterHistory(rows,{query='',state='all',role='all',type='all'}={}){const terms=query.toLowerCase().trim().split(/\s+/).filter(Boolean);return rows.filter(row=>(state==='all'||row.state===state)&&(role==='all'||row.role===role)&&(type==='all'||row.type===type)&&terms.every(term=>[row.title,row.type,row.state].join(' ').toLowerCase().includes(term))).sort((a,b)=>String(b.created_at).localeCompare(String(a.created_at)));}
export async function loadOperationalHistory(client,mode,user){
 if(mode!=='staging')return {rows:[],unavailable:[],inactive:true};
 const current=await client.auth.getUser();if(current.error||current.data?.user?.id!==user.id)throw new Error('Session changed.');
 // The shared probe reports whether the operational tables are installed.
 // Without them the page reads as "not connected yet" and makes no failing request.
 const shared=await client.rpc('stage3_capabilities');
 if(shared.error||shared.data?.operations!==true)return {rows:[],unavailable:[],inactive:true};
 const sources=[['shopping','shop_order_requests','buyer_id','seller_id'],['food','food_orders','customer_id','merchant_id'],['delivery','delivery_jobs','customer_id','courier_id'],['stay','stay_reservation_requests','guest_id','host_id'],['event','event_reservations','buyer_id','organiser_id'],['work','marketplace_work_requests','requester_id','provider_id']];
 const results=[];let schemaMissing=false;
 // Probe one system at a time. If the operational tables are not installed yet,
 // stop after the first miss instead of firing six requests that all fail.
 for(const [type,table,a,b] of sources){
  if(schemaMissing){results.push({type,unavailable:true,rows:[]});continue;}
  try{
   const value=await client.from(table).select(['id','state','created_at',a,b,...(type==='work'?['kind','title_snapshot']:type==='delivery'?['pickup_area','destination_area']:[])].join(',')).or(`${a}.eq.${user.id},${b}.eq.${user.id}`).order('created_at',{ascending:false}).limit(50);
   if(value.error){if(['PGRST205','42P01'].includes(value.error.code)||value.status===404)schemaMissing=true;throw new Error();}
   results.push({type,rows:(value.data||[]).map(row=>historyItem(type,row,user.id)).filter(Boolean)});
  }catch{results.push({type,unavailable:true,rows:[]});}
 }
 const rows=results.flatMap(value=>value.rows);
 const unavailable=results.filter(value=>value.unavailable).map(value=>value.type);
 return {rows,unavailable,inactive:schemaMissing&&rows.length===0};
}

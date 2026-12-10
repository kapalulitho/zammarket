import {useEffect,useState} from 'react';
import {supabase} from '../supabase';
import {notificationRows} from '../lib/notificationTools';
import {useStage3} from '../lib/stage3';
import {BackendNotice,ModuleEmpty} from './Stage3Shared';

export default function NotificationInbox({user,onNavigate}){
  const capability=useStage3();
  const [rows,setRows]=useState([]),[loaded,setLoaded]=useState(false),[error,setError]=useState(''),[revision,setRevision]=useState(0),[unreadOnly,setUnreadOnly]=useState(false),[marking,setMarking]=useState(false);
  useEffect(()=>{if(!capability.ready)return;let active=true;supabase.from('marketplace_notifications').select('*').eq('recipient_id',user.id).order('created_at',{ascending:false}).limit(50).then(value=>{if(!active)return;if(value.error)throw new Error();setRows(value.data||[]);setError('');}).catch(()=>{if(active)setError('Notifications could not be loaded. Nothing has changed.');}).finally(()=>{if(active)setLoaded(true);});return()=>{active=false;};},[capability.ready,user.id,revision]);
  async function mark(row,read){if(marking||row.recipient_id!==user.id)return;setMarking(true);try{const identity=await supabase.auth.getUser();if(identity.error||identity.data.user?.id!==user.id)throw new Error();const value=await supabase.from('marketplace_notifications').update({read_at:read?new Date().toISOString():null}).eq('id',row.id).eq('recipient_id',user.id).select('id').single();if(value.error||value.data?.id!==row.id)throw new Error();setRevision(x=>x+1);}catch{setError('Notification update could not be confirmed. Refresh before retrying.');}finally{setMarking(false);}}
  const own=notificationRows(rows,user.id),filtered=own.filter(row=>!unreadOnly||!row.read_at),loading=capability.loading||(capability.ready&&!loaded);
  return <section className="platform-page"><span className="eyebrow">YOUR UPDATES</span><h1>Notifications</h1><BackendNotice capability={capability}/>{error&&<p role="alert">{error}</p>}<div className="listing-actions"><button onClick={()=>onNavigate('History')}>Orders, applications & bookings</button><button onClick={()=>onNavigate('Messages')}>Product messages</button><button onClick={()=>onNavigate('Enquiries')}>Module enquiries</button><button onClick={()=>onNavigate('Safety')}>Safety & support</button><button disabled={marking} onClick={()=>setRevision(x=>x+1)}>Refresh notifications</button></div><label className="consent-row"><input type="checkbox" checked={unreadOnly} onChange={event=>setUnreadOnly(event.target.checked)}/>Unread only ({own.filter(row=>!row.read_at).length} in loaded records)</label>{loading?<p role="status">Loading your updates…</p>:filtered.length?filtered.map(row=><article className="notification-item" key={row.id}><h2>{row.title}</h2>{row.body&&<p className="preserve-lines">{row.body}</p>}<small>{new Date(row.created_at).toLocaleString('en-ZM',{timeZone:'Africa/Lusaka'})} (Zambia)</small><div className="listing-actions"><button onClick={()=>onNavigate(row.page)}>Open related dashboard</button><button disabled={marking} onClick={()=>mark(row,!row.read_at)}>{row.read_at?'Mark unread':'Mark read'}</button></div></article>):<ModuleEmpty title={error?'No loaded matching updates; notifications are unavailable.':unreadOnly?'No unread updates in the loaded records.':'No updates in the loaded records.'}/>}</section>;
}

export function EnquiryInbox({user}){
  const capability=useStage3();
  const [rows,setRows]=useState([]),[loaded,setLoaded]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState(''),[revision,setRevision]=useState(0),[busy,setBusy]=useState(false);
  useEffect(()=>{if(!capability.ready||!user)return;let active=true;supabase.from('module_enquiries').select('*,entry:community_entries(title,kind)').or(`sender_id.eq.${user.id},recipient_id.eq.${user.id}`).order('created_at',{ascending:false}).limit(50).then(value=>{if(!active)return;if(value.error)throw new Error();setRows(value.data||[]);setError('');}).catch(()=>{if(active)setError('Enquiries could not be loaded. Nothing has changed.');}).finally(()=>{if(active)setLoaded(true);});return()=>{active=false;};},[capability.ready,user,revision]);
  async function reply(event,row){
    event.preventDefault();if(busy||row.recipient_id!==user.id)return;
    const body=String(new FormData(event.currentTarget).get('reply')||'').trim();
    if(body.length<1)return;
    setBusy(true);setError('');setNotice('');
    try{
      const identity=await supabase.auth.getUser();
      if(identity.error||identity.data.user?.id!==user.id)throw new Error('Sign in again before replying.');
      const value=await supabase.from('module_enquiries').update({reply:body.slice(0,4000)}).eq('id',row.id).eq('recipient_id',user.id).select('id').single();
      if(value.error||value.data?.id!==row.id)throw new Error('The reply could not be confirmed. Refresh before retrying.');
      event.currentTarget.reset();setNotice('Reply sent.');setRevision(x=>x+1);
    }catch(failure){setError(failure.message||'The reply could not be sent. Refresh before retrying.');}
    finally{setBusy(false);}
  }
  const loading=capability.loading||(capability.ready&&!loaded);
  return <section className="platform-page"><span className="eyebrow">PRIVATE MESSAGES</span><h1>Enquiries</h1><p>Questions about events, jobs, services and learning listings. Only you and the other person can read a thread.</p><BackendNotice capability={capability}/>{error&&<p role="alert">{error}</p>}{notice&&<p role="status">{notice}</p>}
    {loading?<p role="status">Loading enquiries…</p>:rows.length?rows.map(row=>{const mine=row.sender_id===user.id;const title=row.entry?.title||'Listing unavailable';return <article className="managed-listing" key={row.id}><span className="eyebrow">{mine?'YOU ASKED':'SOMEONE ASKED YOU'} · {row.entry?.kind||'listing'}</span><h2>{title}</h2><p className="preserve-lines"><strong>{mine?'Your question':'Their question'}:</strong> {row.body}</p>{row.reply?<p className="preserve-lines"><strong>Reply:</strong> {row.reply}</p>:mine?<p className="muted">Awaiting a reply.</p>:<form className="module-form" onSubmit={event=>reply(event,row)}><label>Your reply<textarea name="reply" required minLength={1} maxLength={4000} rows={3} placeholder="Answer their question without sharing private details"/></label><button className="secondary-button" disabled={busy}>{busy?'Sending…':'Send reply'}</button></form>}<small>{new Date(row.created_at).toLocaleString('en-ZM',{timeZone:'Africa/Lusaka'})} (Zambia)</small></article>;}):<ModuleEmpty title={capability.ready?'No enquiries yet.':'Enquiries are not open yet.'}>{capability.ready?'Open an event, job, service or learning listing and send the owner a question.':null}</ModuleEmpty>}
  </section>;
}

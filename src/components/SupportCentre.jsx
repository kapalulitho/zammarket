import {useEffect,useState} from 'react';
import {supabase,backendMode} from '../supabase';

const categories=[['general','General'],['account','Account'],['billing','Billing'],['safety','Safety'],['technical','Technical'],['business','Business']];

function stamp(value){
  if(!value)return '';
  return new Date(value).toLocaleString('en-ZM',{timeZone:'Africa/Lusaka'})+' (Zambia)';
}

export default function SupportCentre({user}){
  const [tickets,setTickets]=useState([]),[loaded,setLoaded]=useState(backendMode!=='staging'||!user?.id),[error,setError]=useState(''),[notice,setNotice]=useState(''),[busy,setBusy]=useState(false),[revision,setRevision]=useState(0),[openId,setOpenId]=useState(''),[thread,setThread]=useState(null);

  useEffect(()=>{
    if(backendMode!=='staging'||!user?.id)return;
    let active=true;
    (async()=>{
      try{
        const list=await supabase.rpc('support_my_tickets',{p_limit:50});
        if(!active)return;
        if(list.error)throw new Error();
        setTickets(Array.isArray(list.data)?list.data:[]);
        if(openId){
          const detail=await supabase.rpc('support_thread',{p_ticket:openId});
          if(!active)return;
          if(detail.error)throw new Error();
          setThread(detail.data);
        }
        setError('');
      }catch{if(active)setError('Your support requests could not be loaded. Nothing has changed.');}
      finally{if(active)setLoaded(true);}
    })();
    return()=>{active=false;};
  },[user?.id,revision,openId]);

  function openTicket(id){
    setError('');setNotice('');
    if(id===openId){setRevision(x=>x+1);return;}
    setThread(null);setOpenId(id);
  }

  async function create(event){
    event.preventDefault();
    if(busy)return;
    const formElement=event.currentTarget;
    const form=new FormData(formElement);
    setBusy(true);setError('');setNotice('');
    try{
      const identity=await supabase.auth.getUser();
      if(identity.error||identity.data.user?.id!==user.id)throw new Error();
      const value=await supabase.rpc('support_open',{p_subject:form.get('subject'),p_category:form.get('category'),p_body:form.get('body')});
      if(value.error||!value.data?.id)throw new Error();
      formElement.reset();
      setNotice('Your request was sent. Replies appear here and in Notifications.');
      setOpenId(value.data.id);
      setRevision(x=>x+1);
    }catch{setError('Your request could not be sent. Check your connection and try again.');}
    finally{setBusy(false);}
  }

  async function reply(event){
    event.preventDefault();
    if(busy||!openId)return;
    const formElement=event.currentTarget;
    const form=new FormData(formElement);
    setBusy(true);setError('');setNotice('');
    try{
      const value=await supabase.rpc('support_reply',{p_ticket:openId,p_body:form.get('body')});
      if(value.error||!value.data?.ok)throw new Error();
      formElement.reset();
      setNotice('Your reply was added.');
      setRevision(x=>x+1);
    }catch{setError('Your reply could not be sent. Refresh and try again.');}
    finally{setBusy(false);}
  }

  async function closeTicket(){
    if(busy||!openId)return;
    setBusy(true);setError('');setNotice('');
    try{
      const value=await supabase.rpc('support_close',{p_ticket:openId});
      if(value.error||!value.data?.ok)throw new Error();
      setNotice('This support request is now closed.');
      setRevision(x=>x+1);
    }catch{setError('The request could not be closed. Refresh and try again.');}
    finally{setBusy(false);}
  }

  return <section className="support-centre">
    <h2>Support requests</h2>
    {backendMode!=='staging'?<p className="setup-notice">Support is not available on this connection. Nothing is sent from this page.</p>:!user?<p className="setup-notice">Sign in to contact support. Please do not include passwords, verification codes or payment details.</p>:<>
      {error&&<p role="alert">{error}</p>}
      {notice&&<p role="status">{notice}</p>}
      <form className="module-form" onSubmit={create}>
        <label>Subject<input name="subject" required minLength={3} maxLength={160} placeholder="A short summary"/></label>
        <label>Category<select name="category" defaultValue="general">{categories.map(([value,label])=><option key={value} value={value}>{label}</option>)}</select></label>
        <label>What happened<textarea name="body" required minLength={10} maxLength={4000} placeholder="Tell us what you need help with."/></label>
        <p>Describe the issue without passwords, verification codes or payment details. A support request does not by itself change a restriction, verification or payment decision.</p>
        <button disabled={busy}>{busy?'Sending…':'Send support request'}</button>
      </form>
      <h3>Your requests</h3>
      {!loaded?<p role="status">Loading your support requests…</p>:tickets.length?tickets.map(ticket=><article className="managed-listing" key={ticket.id}>
        <strong>{ticket.subject}</strong>
        <p>{ticket.category} — {ticket.state} — {ticket.message_count} message{ticket.message_count===1?'':'s'}</p>
        {ticket.last_message&&<p className="preserve-lines">{ticket.last_message}</p>}
        <small>{stamp(ticket.created_at)} · Reference {ticket.id}</small>
        <div className="listing-actions"><button disabled={busy} onClick={()=>openTicket(ticket.id)}>{openId===ticket.id?'Refresh conversation':'View conversation'}</button></div>
      </article>):<p>You have not sent a support request yet.</p>}
      {openId&&thread&&<div className="support-thread">
        <h3>{thread.ticket?.subject}</h3>
        <p>{thread.ticket?.category} — {thread.ticket?.state} · reference {thread.ticket?.id}</p>
        {thread.events?.length?thread.events.map(event=><article className={'support-event'+(event.mine?' mine':'')} key={event.id}><p className="preserve-lines">{event.body}</p><small>{event.mine?'You':'Support'} · {stamp(event.created_at)}</small></article>):<p>No messages yet.</p>}
        {thread.ticket?.state!=='closed'?<form className="module-form" onSubmit={reply}><label>Add a reply<textarea name="body" required minLength={1} maxLength={4000}/></label><div className="listing-actions"><button disabled={busy}>Send reply</button><button type="button" className="text-button" disabled={busy} onClick={closeTicket}>Close request</button></div></form>:<p className="setup-notice">This request is closed. Open a new request if you need more help.</p>}
      </div>}
    </>}
  </section>;
}

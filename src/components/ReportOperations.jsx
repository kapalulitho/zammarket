import {useEffect,useState} from 'react';
import {supabase,backendMode} from '../supabase';

function human(value){
  return String(value||'').replaceAll('_',' ');
}

export default function ReportOperations({user,drafts,onStored}){
  const [rows,setRows]=useState(backendMode==='staging'&&user?.id?null:[]),[error,setError]=useState(''),[notice,setNotice]=useState(''),[busy,setBusy]=useState(false),[revision,setRevision]=useState(0),[selected,setSelected]=useState('');

  useEffect(()=>{let active=true;if(backendMode!=='staging'||!user?.id)return;supabase.rpc('my_safety_requests',{p_limit:50}).then(value=>{if(!active)return;if(value.error)throw new Error();setRows(Array.isArray(value.data)?value.data:[]);setError('');}).catch(()=>{if(active)setError('Your reports could not be loaded. Anything you have written here is still safe on this device.');});return()=>{active=false;};},[user?.id,revision]);

  const fingerprint=row=>JSON.stringify([row.kind,row.target,row.reason,row.details]);

  async function submit(event){
    event.preventDefault();
    if(busy||rows===null)return;
    const draft=drafts.find(row=>fingerprint(row)===selected);
    if(!draft)return;
    setBusy(true);setNotice('');setError('');
    try{
      const identity=await supabase.auth.getUser();
      if(identity.error||identity.data.user?.id!==user.id)throw new Error();
      const value=await supabase.rpc('prepare_safety_submission',{p_kind:draft.kind,p_target:draft.target,p_reason:draft.reason,p_description:draft.details});
      if(value.error||!value.data?.id)throw new Error();
      setNotice(value.data.duplicate
        ?'This report is already open. We kept the existing one and did not create a duplicate.'
        :'Your report was received. We will review it and update its status here.');
      onStored?.(draft);
      setSelected('');
      setRevision(x=>x+1);
    }catch{
      setError('Your report could not be sent. Check your connection and try again. If you are unsure, check the status below before resending.');
    }finally{setBusy(false);}
  }

  return <section>
    {backendMode!=='staging'?<p className="setup-notice">Reporting is not available on this connection. Your report stays on this device and nothing is sent.</p>:<>
      {drafts.length>0&&<>
        <h2>Send your report</h2>
        {error&&<p role="alert">{error}</p>}
        {notice&&<p role="status">{notice}</p>}
        <form className="module-form" onSubmit={submit}>
          <label>Report ready to send<select value={selected} onChange={event=>setSelected(event.target.value)} required><option value="">Choose a report</option>{drafts.map(row=><option key={fingerprint(row)} value={fingerprint(row)}>{human(row.kind)} — {row.target} — {row.reason}</option>)}</select></label>
          <p>We share this only with the people who review reports. Please keep passwords, verification codes and payment details out of it.</p>
          <button disabled={busy||rows===null||!selected}>{busy?'Sending…':'Send report'}</button>
        </form>
      </>}
      <h2>Reports you sent</h2>
      {error&&drafts.length===0&&<p role="alert">{error}</p>}
      {notice&&drafts.length===0&&<p role="status">{notice}</p>}
      <button className="text-button" disabled={busy} onClick={()=>setRevision(x=>x+1)}>Check report status</button>
      {rows===null?<p role="status">Checking your reports…</p>:rows.length?rows.map(row=><article className="managed-listing" key={row.id}>
        <strong>{row.target_id}</strong>
        <p>{human(row.target_kind)} — {row.reason} — {human(row.state)}</p>
        {row.last_action&&<small>Latest update: {human(row.last_action)}</small>}
        <small>Reference {row.id}</small>
      </article>):<p>You have not sent a report yet.</p>}
    </>}
  </section>;
}

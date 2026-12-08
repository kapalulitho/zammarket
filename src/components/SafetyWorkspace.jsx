import ReportOperations from './ReportOperations';
import SupportCentre from './SupportCentre';
import {useState} from 'react';
import {reportReasons,safetyDraft} from '../lib/operations';
import {downloadPlan,planningText} from '../lib/planningExport';

export default function SafetyWorkspace({onNavigate,initialTarget,user}){
  const [drafts,setDrafts]=useState([]),[error,setError]=useState('');
  return <section className="platform-page">
    <span className="eyebrow">TRUST &amp; SAFETY</span>
    <h1>Trade with care.</h1>
    <p>Check the seller, inspect goods and agree clear terms before you pay. Never share passwords or verification codes. A profile or a marked-sold listing does not prove a completed transaction.</p>
    <div className="setup-notice">
      <strong>What happens when you send a report</strong>
      <p>Your report stays private and is reviewed by a person. Sending one does not by itself verify a business, hide a listing or move money. Please do not include identity documents, payment details or private contact information.</p>
    </div>
    <form className="module-form form-page" onSubmit={event=>{event.preventDefault();try{if(drafts.length>=10)throw new Error('You can keep up to ten reports open at a time.');const draft=safetyDraft(Object.fromEntries(new FormData(event.currentTarget)));if(drafts.some(row=>row.kind===draft.kind&&row.target===draft.target&&row.reason===draft.reason))throw new Error('You have already added a report for this reference and reason.');setDrafts(rows=>[...rows,draft]);setError('');event.currentTarget.reset();}catch(failure){setError(failure.message);}}}>
      <label>What are you reporting?<select name="kind" defaultValue={initialTarget?.kind||'listing'}><option value="listing">A listing</option><option value="user">A person</option><option value="business_verification">A business</option></select></label>
      <label>Reference<input name="target" defaultValue={initialTarget?.reference||''} placeholder="Listing link, username or business name" required minLength={3} maxLength={200}/></label>
      <label>Reason<select name="reason">{reportReasons.map(reason=><option key={reason}>{reason}</option>)}</select></label>
      <label>What happened?<textarea name="details" placeholder="Describe the problem without personal or payment details." required minLength={20} maxLength={2000}/></label>
      {error&&<p role="alert">{error}</p>}
      <button className="secondary-button">Add to report</button>
    </form>
    <h2>Reports you have started</h2>
    {drafts.length?drafts.map((row,index)=><article className="managed-listing" key={index}>
      <span className="service-state">Not sent yet</span>
      <h3>{row.target}</h3>
      <p>{row.kind==='business_verification'?'Business report':row.reason}</p>
      <p className="preserve-lines">{row.details}</p>
      <button className="text-button" onClick={()=>downloadPlan('Safety preparation',planningText(row.target,`${row.kind}\n${row.reason}\n${row.details}`))}>Download a copy</button>
      <button className="text-button" onClick={()=>setDrafts(rows=>rows.filter((_,at)=>at!==index))}>Remove</button>
    </article>):<p>You have not started a report. Anything you add above stays on this device until you send it.</p>}
    <ReportOperations user={user} drafts={drafts} onStored={saved=>setDrafts(rows=>rows.filter(row=>row!==saved))}/>
    <SupportCentre user={user}/>
    <details>
      <summary>Before you send a report</summary>
      <ul>
        <li>Check that the listing, person or business reference is correct.</li>
        <li>Describe what happened using facts you can support.</li>
        <li>Keep identity documents and payment details out of the report.</li>
        <li>A report is reviewed; it does not by itself change a listing, account or payment.</li>
      </ul>
    </details>
    <button className="text-button" onClick={()=>onNavigate('Business')}>Back to your business</button>
  </section>;
}

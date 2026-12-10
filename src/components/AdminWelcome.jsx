import {useEffect,useState} from 'react';
import {supabase,backendMode} from '../supabase';
import {controlAccess, visibleSections} from '../lib/controlCentre';

// The first page an administrator sees. It answers three questions in order:
// may I enter, what am I responsible for, and where do I go next.
export default function AdminWelcome({user,onNavigate}){
  const [access,setAccess]=useState(()=>backendMode!=='staging'?{phase:'unavailable'}:{phase:'checking'});
  const [revision,setRevision]=useState(0);

  useEffect(()=>{
    let active=true;
    if(backendMode!=='staging'||!user?.id)return undefined;
    supabase.rpc('admin_session')
      .then(({data,error})=>{
        if(!active)return;
        if(error)throw error;
        setAccess(controlAccess(data));
      })
      .catch(()=>{if(active)setAccess({phase:'unavailable'});});
    return()=>{active=false;};
  },[user?.id,revision]);

  if(access.phase==='checking')return <section className="platform-page"><span className="eyebrow">ADMINISTRATION</span><h1>Checking your access…</h1><p role="status" className="muted">Asking the server whether this account may enter the Control Centre.</p></section>;

  if(access.phase==='authorized'){
    const groups=visibleSections(access.capabilities);
    const items=groups.flatMap(group=>group.items);
    return <section className="platform-page admin-welcome">
      <span className="eyebrow">ADMINISTRATION</span>
      <h1>Welcome, {access.roleLabel}.</h1>
      <p className="muted">You are signed in on staging with multi-factor verification. Everything you approve here takes effect in the marketplace and is written to the tamper-proof audit log.</p>
      <div className="business-tool-grid">
        <button onClick={()=>onNavigate('Control Centre')}><span><strong>Open Control Centre</strong><small>Approve, verify, moderate and review.</small></span></button>
        <button onClick={()=>onNavigate('Business')}><span><strong>Your own business</strong><small>Manage the shop or workplace you created.</small></span></button>
        <button onClick={()=>onNavigate('Safety')}><span><strong>Reports and support</strong><small>Read what members sent you.</small></span></button>
      </div>
      <h2>What you can reach</h2>
      <p className="muted">{items.length} sections are available to the {access.roleLabel.toLowerCase()} role. Sections you do not hold a capability for stay hidden.</p>
      <div className="admin-welcome-groups">{groups.map(group=><article key={group.group}><h3>{group.group}</h3><ul>{group.items.map(item=><li key={item.id}><button className="text-button" onClick={()=>onNavigate('Control Centre')}>{item.label}</button></li>)}</ul></article>)}</div>
      <div className="setup-notice"><strong>Approval before publication</strong><p>Nothing you do here publishes on its own unless the platform switch for that area is turned on deliberately. Enforcement, finance and business publication stay off until you decide otherwise.</p></div>
      <button className="secondary-button" onClick={()=>setRevision(value=>value+1)}>Check access again</button>
    </section>;
  }

  if(access.phase==='mfa_required'){
    return <section className="platform-page admin-welcome">
      <span className="eyebrow">ADMINISTRATION</span>
      <h1>One more step, {access.roleLabel}.</h1>
      <p className="muted">Your account holds an administrative role, but this session has not been verified with an authenticator yet. Open the Control Centre to enter your six-digit code.</p>
      <button className="primary-button" onClick={()=>onNavigate('Control Centre')}>Verify and open Control Centre</button>
      <button className="text-button" onClick={()=>onNavigate('Home')}>Back to the marketplace</button>
    </section>;
  }

  if(access.phase==='signed_out'){
    return <section className="platform-page admin-welcome">
      <span className="eyebrow">ADMINISTRATION</span>
      <h1>Sign in to continue</h1>
      <p className="muted">Administrative access needs a verified staff account. Sign in, then come back to this page.</p>
      <button className="primary-button" onClick={()=>onNavigate('Sign In')}>Go to sign in</button>
    </section>;
  }

  if(access.phase==='unavailable'){
    return <section className="platform-page admin-welcome">
      <span className="eyebrow">ADMINISTRATION</span>
      <h1>Administration is not open on this connection</h1>
      <p className="muted">Administrative tools run on the isolated staging environment only. Nothing about your account or data changes on this connection.</p>
      <div className="business-tool-grid">
        <button onClick={()=>onNavigate('Business')}><span><strong>Your business</strong><small>Manage your shop or workplace.</small></span></button>
        <button onClick={()=>onNavigate('Safety')}><span><strong>Reports and support</strong><small>Send a report or ask for help.</small></span></button>
        <button onClick={()=>onNavigate('Home')}><span><strong>Back to the marketplace</strong><small>Continue browsing ZamNexus.</small></span></button>
      </div>
    </section>;
  }

  return <section className="platform-page admin-welcome">
    <span className="eyebrow">ADMINISTRATION</span>
    <h1>{access.phase==='disabled'?'Your administrator access is paused':'This account is not an administrator'}</h1>
    <p className="muted">Administrator access is granted only by the owner through a server-side role. Nothing in your profile, account type or browser can make you an administrator.</p>
    <div className="setup-notice"><strong>What to do instead</strong><p>Keep using your seller workspace, reports and support. If you were expecting access, ask the owner to grant the role in Control Centre → Staff &amp; roles.</p></div>
    <div className="business-tool-grid">
      <button onClick={()=>onNavigate('Business')}><span><strong>Your business</strong><small>Manage your shop or workplace.</small></span></button>
      <button onClick={()=>onNavigate('Safety')}><span><strong>Reports and support</strong><small>Send a report or ask for help.</small></span></button>
      <button onClick={()=>onNavigate('Home')}><span><strong>Back to the marketplace</strong><small>Continue browsing ZamNexus.</small></span></button>
    </div>
  </section>;
}

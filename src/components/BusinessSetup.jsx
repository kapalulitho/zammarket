import {useEffect,useMemo,useState} from 'react';
import {supabase,backendMode} from '../supabase';
import {createBusinessRepository} from '../lib/businessRepository';
import {
  businessTypes,
  businessTypeForKind,
  statusLabel,
  verificationLabel,
  setupValues,
} from '../lib/businessSetup';
import {defaultServiceType, serviceTypes, serviceTypeLabel} from '../lib/serviceTypes';

const emptyForm = {type: 'shop', service_type: 'shop'};
const formNouns = {shop: 'your shop', workplace: 'your workplace', personal: 'your personal seller profile'};

export default function BusinessSetup({user,onNavigate,organisations:provided,onChanged,onEditOpened,showList=true,editId=''}){
  const repository=useMemo(()=>createBusinessRepository(supabase,backendMode,user),[user]);
  const controlled=provided!==undefined;
  const [loadedRows,setLoadedRows]=useState(null);
  const rows=controlled?provided:loadedRows;
  const [form,setForm]=useState(null);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState('');
  const [notice,setNotice]=useState('');
  const [revision,setRevision]=useState(0);

  useEffect(()=>{
    if(controlled||!user?.id)return;
    let active=true;
    repository.load()
      .then(value=>{if(active){setLoadedRows(value.organisations);setError('');}})
      .catch(()=>{if(active){setLoadedRows([]);setError('Saved businesses could not be loaded. Nothing has changed; reload when the connection is back.');}});
    return()=>{active=false;};
  },[controlled,repository,revision,user]);

  useEffect(()=>{
    if(!editId||!rows)return;
    const row=rows.find(item=>item.id===editId);
    if(!row)return;
    setForm({...emptyForm,type:businessTypeForKind(row.kind).key,service_type:row.service_type||defaultServiceType(row.kind),record:row});
    onEditOpened?.();
  },[editId,rows,onEditOpened]);

  if(!user)return <section className="business-setup"><h2>Shops and workplaces</h2><p>Sign in to create a shop or a workplace.</p><button className="primary-button" onClick={()=>onNavigate?.('Sign In')}>Sign in</button></section>;

  const savingOpen=backendMode==='staging';

  function start(type){setError('');setNotice('');const kind=businessTypes.find(item=>item.key===type)?.kind;setForm({...emptyForm,type,service_type:defaultServiceType(kind)});}
  function edit(row){setError('');setNotice('');setForm({type:businessTypeForKind(row.kind).key,service_type:row.service_type||defaultServiceType(row.kind),record:row});}
  function cancel(){setForm(null);}

  async function save(event){
    event.preventDefault();
    if(busy)return;
    const element=event.currentTarget;
    const values=Object.fromEntries(new FormData(element));
    if(form.type!=='personal'&&!values.service_type){setError('Choose the business dashboard.');return;}
    for(const key of ['show_location','show_phone','show_whatsapp','show_public_email'])values[key]=values[key]==='on';
    setBusy(true);setError('');setNotice('');
    try{
      const file=element.elements.logo?.files?.[0];
      const path=file?await repository.upload(file,'business-media'):undefined;
      await repository.saveOrganisation(setupValues(values),form.record?.id,path);
      setNotice(form.record?'Changes saved. Your business stays a draft until an administrator approves it.':'Saved. Your business is a draft until an administrator approves it.');
      setForm(null);
      onChanged?.();
      if(!controlled)setRevision(value=>value+1);
    }catch(failure){
      setError(failure.message||'The business could not be saved. Your text is still in the form; try again.');
    }finally{
      setBusy(false);
    }
  }

  return <section className="business-setup">
    <h2>Shops and workplaces</h2>
    <p className="muted">Create a shop to sell products, or a workplace for an office, employer or company. Everything you create starts as a private draft: an administrator reviews it before it can appear in the marketplace.</p>
    {!savingOpen&&<div className="setup-notice"><strong>Creating businesses is open on staging only</strong><p>This connection is not the staging environment, so saving is switched off here. Nothing you type is sent anywhere.</p></div>}
    {error&&<p role="alert">{error}</p>}
    {notice&&<p role="status" className="business-setup-notice">{notice}</p>}

    {!form&&<>
      <div className="business-type-grid">
        {businessTypes.map(type=><article className="business-type-card" key={type.key}>
          <h3>{type.label}</h3>
          <p>{type.summary}</p>
          <button className="primary-button" disabled={busy||!savingOpen} onClick={()=>start(type.key)}>{type.cta}</button>
        </article>)}
      </div>
      {showList&&<><h3>Your businesses</h3>
      {rows===null?<p role="status">Loading your businesses…</p>:rows.length===0?<p className="muted">Nothing created yet. Choose a shop or a workplace above to begin.</p>:
        <div className="business-draft-list">{rows.map(row=>{
          const type=businessTypeForKind(row.kind);
          const dashboard=serviceTypeLabel(row.service_type,type.label);
          return <article className="business-draft-card" key={row.id}>
            <header>
              <h4>{row.name}</h4>
              <span className="business-draft-type">{dashboard}</span>
            </header>
            <p className="business-draft-meta">{row.location||'No town yet'} · {statusLabel(row.status)}</p>
            <p className="business-draft-meta">{verificationLabel(row.verification_state)}</p>
            {row.description&&<p>{row.description}</p>}
            <button className="secondary-button" disabled={busy||!savingOpen} onClick={()=>edit(row)}>Edit details</button>
          </article>;
        })}</div>}
      </>}
    </>}

    {form&&<form className="module-form form-page business-setup-form" onSubmit={save}>
      <h3>{form.record?'Edit':'Create'} {formNouns[form.type]??'your business'}</h3>
      {form.record&&<p className="muted">You are editing an existing draft. Saving keeps its current review status.</p>}
      <label>What are you creating?
        <select name="type" value={form.type} onChange={event=>{const type=event.target.value;const kind=businessTypes.find(item=>item.key===type)?.kind;setForm(current=>({...current,type,service_type:defaultServiceType(kind)}));}}>
          {businessTypes.map(type=><option key={type.key} value={type.key}>{type.label}</option>)}
        </select>
      </label>
      {form.type!=='personal'&&<label>What best describes this business?
        <select name="service_type" value={form.service_type||''} onChange={event=>setForm(current=>({...current,service_type:event.target.value}))} required>
          <option value="">Choose a dashboard</option>
          {serviceTypes.map(type=><option key={type.key} value={type.key}>{type.label}</option>)}
        </select>
        <small>This decides which tools appear in the workspace.</small>
      </label>}
      <label>Name<input name="name" required minLength={3} maxLength={100} defaultValue={form.record?.name} placeholder="e.g. Chilenje Hardware"/></label>
      <label>What do you offer?<textarea name="description" required minLength={10} maxLength={3000} defaultValue={form.record?.description} placeholder="A short, honest description people will read."/></label>
      <label>Town or area<input name="location" required minLength={2} maxLength={200} defaultValue={form.record?.location} placeholder="e.g. Lusaka, Chilenje"/></label>
      <fieldset>
        <legend>Public contacts (optional)</legend>
        <label>Phone<input name="phone" maxLength={18} defaultValue={form.record?.phone} placeholder="+260971234567"/></label>
        <label className="consent-row"><input type="checkbox" name="show_phone" defaultChecked={form.record?.show_phone}/> Show the phone number publicly</label>
        <label>WhatsApp<input name="whatsapp" maxLength={18} defaultValue={form.record?.whatsapp} placeholder="+260971234567"/></label>
        <label className="consent-row"><input type="checkbox" name="show_whatsapp" defaultChecked={form.record?.show_whatsapp}/> Show the WhatsApp number publicly</label>
        <label>Public email<input name="public_email" type="email" maxLength={254} defaultValue={form.record?.public_email} placeholder="shop@example.com"/></label>
        <label className="consent-row"><input type="checkbox" name="show_public_email" defaultChecked={form.record?.show_public_email}/> Show the email publicly</label>
        <label className="consent-row"><input type="checkbox" name="show_location" defaultChecked={form.record?.show_location??true}/> Show the town publicly</label>
      </fieldset>
      <label>Logo (optional, up to 2 MB)<input type="file" name="logo" accept="image/jpeg,image/png,image/webp"/></label>
      <div className="business-setup-actions">
        <button className="primary-button" disabled={busy||!savingOpen}>{busy?'Saving…':form.record?'Save changes':'Save as draft'}</button>
        <button type="button" className="secondary-button" disabled={busy} onClick={cancel}>Cancel</button>
      </div>
      <p className="muted">Saving never publishes anything. You can ask an administrator to review it once it looks right.</p>
    </form>}
  </section>;
}

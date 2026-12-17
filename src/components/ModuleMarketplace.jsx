import FilterPanel from './FilterPanel';
import {validatePhoto} from '../lib/listings';
import {communityEntryId,communityEntryUrl} from '../lib/communityLinks';
import {useScopedSearch} from '../lib/useScopedSearch';
import {jobCategories} from '../lib/careerEvents';
import WorkflowNotebook from './WorkflowNotebook';
import ServiceBookingPlanner from './ServiceBookingPlanner';
import ImageGallery from './ImageGallery';
import PublicMemberCard from './PublicMemberCard';
import {OpportunityActions,OpportunityDashboard} from './OpportunityWorkspace';
import {filterOpportunities} from '../lib/opportunities';
import EventTicketPlanner from './EventTicketPlanner';
import CommunityImage from './CommunityImage';
import {useEffect,useRef,useState} from 'react';
import {supabase} from '../supabase';
import {moduleKinds,useStage3,assertStage3User,moduleInput,uploadCommunityMedia,safeStage3Error} from '../lib/stage3';
import {showDeveloperNotes} from '../lib/devNotes';
import {filterCommunity} from '../lib/expansion';
import {BackendNotice} from './Stage3Shared';
import ModuleEnquiries from './ModuleEnquiries';
import {Icon,ListingSkeletons} from './Design';
import {myLabels} from './CategoryActions';

const when=value=>value?new Intl.DateTimeFormat('en-ZM',{timeZone:'Africa/Lusaka',dateStyle:'medium',timeStyle:'short'}).format(new Date(value)):'';
const article=word=>/^[aeiou]/i.test(String(word))?'an':'a';

const categorySuggestions={
  service:['Home & repairs','Trades & construction','Business & professional','Beauty & wellbeing','Creative & design','IT & technology','Events & hospitality','Other'],
  event:['Community','Music & entertainment','Arts & culture','Food & drink','Sports & fitness','Business & networking','Workshops & learning','Other'],
};

const moduleCopy={
  service:{
    title:'Find the right help, nearby.',
    intro:'Browse local professionals for everyday jobs, projects and advice. Search by service and location, compare options and send a direct enquiry.',
  },
  event:{
    title:'See what is happening around you.',
    intro:'Discover events across Zambia or share your own. Browse by category and date, then contact the organiser directly.',
  },
};

function uniqueCategories(values){
  const seen=new Set();
  const result=[];
  for(const value of values){
    const text=String(value??'').trim();
    const key=text.toLowerCase();
    if(!text||seen.has(key))continue;
    seen.add(key);
    result.push(text);
  }
  return result;
}

function dateParts(value){
  if(!value)return null;
  const date=new Date(value);
  if(Number.isNaN(date.getTime()))return null;
  return {
    day:new Intl.DateTimeFormat('en-ZM',{timeZone:'Africa/Lusaka',day:'2-digit'}).format(date),
    month:new Intl.DateTimeFormat('en-ZM',{timeZone:'Africa/Lusaka',month:'short'}).format(date),
  };
}

function priceText(item){
  if(item.price==null||item.price==='')return item.kind==='job'?'Salary not stated':item.kind==='event'?'Price not listed':'Price on request';
  const amount=Number(item.price);
  if(!Number.isFinite(amount))return 'Price not listed';
  if(amount===0&&(item.kind==='event'||item.kind==='learning'))return 'Free';
  const value=`ZMW ${amount.toLocaleString('en-ZM')}`;
  return item.price_unit?`${value} · ${item.price_unit}`:value;
}

export default function ModuleMarketplace({kind,user,onLogin,onSeller,initialSearch='',initialEntry=null,onActivity=()=>{},onNavigate}){
  const [previewItems,setPreviewItems]=useState([]);
  const [savedIds,setSavedIds]=useState([]);
  const [onlySaved,setOnlySaved]=useState(false);
  const previewUrls=useRef(new Set());
  useEffect(()=>()=>{for(const url of previewUrls.current)URL.revokeObjectURL(url);},[]);

  const [eventSort,setEventSort]=useState('soon');
  const [eventCategory,setEventCategory]=useState('');
  const [dashboard,setDashboard]=useState(false);
  const [records,setRecords]=useState([]);
  const [subject,setSubject]=useState('');
  const [minimum,setMinimum]=useState('');
  const [maximum,setMaximum]=useState('');
  const [basis,setBasis]=useState('');
  const [free,setFree]=useState(false);
  const opportunity=['job','learning'].includes(kind);

  const meta=moduleKinds[kind];
  const capability=useStage3();
  const [items,setItems]=useState([]);
  const [loading,setLoading]=useState(true);
  const [error,setError]=useState('');
  const [revision,setRevision]=useState(0);
  const [format,setFormat]=useState('');
  const [upcoming,setUpcoming]=useState(false);
  const [selected,setSelected]=useState(initialEntry?.kind===kind?initialEntry:null);
  const [compose,setCompose]=useState(false);
  const [editing,setEditing]=useState(null);
  const [mine,setMine]=useState(false);
  const [search,setSearch]=useScopedSearch(initialSearch,meta.page);
  const [location,setLocation]=useState('');
  const [busy,setBusy]=useState(false);
  const [notice,setNotice]=useState('');

  useEffect(()=>{
    if(!capability.ready)return;
    let active=true;
    let query=supabase.from('community_entries').select('*').eq('kind',kind).order('created_at',{ascending:false}).limit(60);
    query=mine&&user?query.eq('owner_id',user.id):query.eq('status','published');
    query.then(({data,error:failure})=>{
      if(!active)return;
      if(failure)throw failure;
      setItems(data??[]);
      setError('');
    }).catch(()=>{
      if(active)setError('Could not load listings. Retry when connected.');
    }).finally(()=>{
      if(active)setLoading(false);
    });
    return()=>{active=false;};
  },[capability.ready,kind,mine,user,revision]);

  const [linkId,setLinkId]=useState(()=>communityEntryId(window.location.search));
  useEffect(()=>{
    const changed=()=>setLinkId(communityEntryId(window.location.search));
    window.addEventListener('popstate',changed);
    return()=>window.removeEventListener('popstate',changed);
  },[]);
  useEffect(()=>{
    if(!linkId||linkId==='invalid'||!capability.ready)return;
    let active=true;
    supabase.from('community_entries').select('*').eq('id',linkId).eq('kind',kind).maybeSingle().then(({data,error:failure})=>{
      if(!active)return;
      if(failure||!data||data.kind!==kind){setError('The linked listing is unavailable or you do not have access.');return;}
      setSelected(data);
      setError('');
    }).catch(()=>{if(active)setError('The linked listing could not be loaded.');});
    return()=>{active=false;};
  },[linkId,kind,capability.ready]);

  function backToBrowse(){
    setSelected(null);
    if(linkId){
      const url=new URL(window.location.href);
      url.searchParams.delete('entry');
      window.history.replaceState({},'',url);
      setLinkId(null);
    }
  }

  async function shareEntry(item){
    try{
      const url=communityEntryUrl(window.location.origin,item);
      await navigator.clipboard.writeText(url);
      setNotice('Published listing link copied.');
    }catch(failure){
      setError(failure.message||'Copying is unavailable in this browser.');
    }
  }

  function reload(){
    setLoading(true);
    setRevision(value=>value+1);
  }

  async function save(event){
    event.preventDefault();
    if(!user){onLogin?.();return;}
    if(!capability.ready||busy||editing?.local_only)return;
    const form=event.currentTarget;
    setBusy(true);
    setError('');
    setNotice('');
    try{
      const values=Object.fromEntries(new FormData(form));
      const payload=moduleInput(kind,values);
      const file=form.elements.cover.files?.[0];
      const path=await uploadCommunityMedia(user,file);
      payload.media_paths=path?[path]:editing?.media_paths??[];
      await assertStage3User(user);
      if(editing)delete payload.kind;
      else payload.owner_id=user.id;
      const query=editing
        ?supabase.from('community_entries').update(payload).eq('id',editing.id).eq('owner_id',user.id)
        :supabase.from('community_entries').insert(payload);
      const result=await query.select().single();
      if(result.error)throw result.error;
      setCompose(false);
      setEditing(null);
      setSelected(result.data);
      setNotice(payload.status==='published'?'Published successfully.':'Draft saved.');
      reload();
    }catch(failure){
      setError(failure instanceof Error&&!failure.code?failure.message:safeStage3Error(failure));
    }finally{
      setBusy(false);
    }
  }

  async function archive(item){
    if(!capability.ready||item.local_only||busy)return;
    setBusy(true);
    setError('');
    try{
      const result=await supabase.from('community_entries').update({status:'closed'}).eq('id',item.id).eq('owner_id',user.id).select().single();
      if(result.error)throw result.error;
      setSelected(null);
      setNotice('Listing closed. Its data and enquiries are retained.');
      reload();
    }catch(failure){
      setError(safeStage3Error(failure));
    }finally{
      setBusy(false);
    }
  }

  const [today,setToday]=useState(()=>new Date(Date.now()+7200000).toISOString().slice(0,10));
  useEffect(()=>{
    const timer=setInterval(()=>setToday(new Date(Date.now()+7200000).toISOString().slice(0,10)),60000);
    return()=>clearInterval(timer);
  },[]);

  const allEntries=[...previewItems,...items].filter(item=>item.kind===kind);
  const browseItems=allEntries.filter(item=>!onlySaved||savedIds.includes(item.id));
  const baseMatches=filterCommunity(browseItems,{search,location,format,upcoming,today});
  const opportunityMatches=(opportunity||kind==='service')
    ?filterOpportunities(baseMatches,{kind,category:subject,min:minimum,max:maximum,basis,free})
    :baseMatches;
  const filtered=kind==='event'
    ?baseMatches
      .filter(item=>!eventCategory||String(item.category||'').trim().toLowerCase()===eventCategory.trim().toLowerCase())
      .sort((a,b)=>eventSort==='soon'?String(a.starts_at).localeCompare(String(b.starts_at)):String(b.created_at).localeCompare(String(a.created_at)))
    :opportunityMatches;

  const isEvent=kind==='event';
  const isService=kind==='service';
  const isJob=kind==='job';
  const kindIcon=isEvent?'calendar':isService?'user':isJob?'briefcase':'book';
  const pluralTitle=isService?'Services':isEvent?'Events':isJob?'Jobs':'Learning';
  const pluralLower=isService?'services':isEvent?'events':isJob?'jobs':'learning listings';
  const categoryFieldLabel=isService?'Service category':isEvent?'Event category':isJob?'Job category':meta.category;
  const categoriesInUse=uniqueCategories(allEntries.map(row=>row.category));
  const categoryOptions=uniqueCategories([
    ...categoriesInUse,
    ...(isService||isEvent?categorySuggestions[kind]||[]:[]),
    isEvent?eventCategory:subject,
  ]);
  const categoryRail=(isService||isEvent)?uniqueCategories([
    ...categoriesInUse,
    ...(categorySuggestions[kind]||[]),
    isEvent?eventCategory:subject,
  ]):[];
  const setCategory=value=>{if(isEvent)setEventCategory(value);else setSubject(value);};
  const selectedCategory=isEvent?eventCategory:subject;
  const showPriceFilters=opportunity||isService;
  const showUpcoming=isEvent||isJob;
  const filterCount=[
    format,
    selectedCategory,
    showPriceFilters?basis:'',
    showPriceFilters&&minimum!==''?'minimum':'',
    showPriceFilters&&maximum!==''?'maximum':'',
    isService||kind==='learning'?free?'free':'':'',
    isEvent&&eventSort!=='soon'?'sort':'',
    showUpcoming&&upcoming?'upcoming':'',
  ].filter(Boolean).length;
  const hasAnyQuery=Boolean(search.trim()||location.trim()||filterCount);
  const categoryDatalist=isJob?jobCategories:isService||isEvent?categorySuggestions[kind]||[]:[];
  const heroCopy=moduleCopy[kind]?.intro||meta.intro;
  const heroTitle=moduleCopy[kind]?.title||meta.title;
  const searchPlaceholder=isEvent?'Search events or organisers':isService?'Search services or providers':isJob?'Search jobs or employers':'Search courses or tutors';
  const composeTitle=editing?`Edit ${editing.local_only?'preview':meta.singular}`:`${capability.ready?'Post':'Preview'} ${article(meta.singular)} ${meta.singular}`;
  const showHero=!dashboard&&!compose&&!selected;

  function clearAll(){
    setSearch('');
    setLocation('');
    setFormat('');
    setUpcoming(false);
    setEventCategory('');
    setEventSort('soon');
    setSubject('');
    setMinimum('');
    setMaximum('');
    setBasis('');
    setFree(false);
  }

  function showDiscover(){
    const wasMine=mine;
    setDashboard(false);
    setMine(false);
    setOnlySaved(false);
    setSelected(null);
    setCompose(false);
    if(wasMine)setLoading(capability.ready);
  }

  function showMine(){
    if(!user){onLogin?.();return;}
    const wasMine=mine;
    setDashboard(false);
    setMine(true);
    setOnlySaved(false);
    setSelected(null);
    setCompose(false);
    if(!wasMine)setLoading(capability.ready);
  }

  function toggleSavedView(){
    setOnlySaved(value=>!value);
    setSelected(null);
    setCompose(false);
    setDashboard(false);
  }

  function openCompose(){
    setDashboard(false);
    setCompose(true);
    setEditing(null);
    setSelected(null);
    setNotice('');
    setError('');
  }

  function openEntry(item){
    setSelected(item);
    if(!item.local_only&&['event','service'].includes(kind))onActivity({kind,action:'click',id:item.id,label:item.title,category:item.category,location:item.location});
  }

  async function previewEvent(form){
    setError('');
    setBusy(true);
    try{
      if(previewItems.length>=12&&!editing?.local_only)throw new Error('Keep at most twelve drafts per visit.');
      const payload=moduleInput(kind,Object.fromEntries(new FormData(form)));
      let photos=editing?.local_photos||[];
      const file=form.elements.cover.files?.[0];
      if(file){
        await validatePhoto(file);
        for(const photo of photos){
          if(previewUrls.current.has(photo.src)){URL.revokeObjectURL(photo.src);previewUrls.current.delete(photo.src);}
        }
        const src=URL.createObjectURL(file);
        previewUrls.current.add(src);
        photos=[{src}];
      }
      const row={
        ...payload,
        id:editing?.local_only?editing.id:'local-'+kind+'-'+crypto.randomUUID(),
        status:'draft',
        local_only:true,
        owner_id:user?.id,
        media_paths:[],
        local_photos:photos,
        created_at:new Date().toISOString(),
      };
      setPreviewItems(rows=>[row,...rows.filter(item=>item.id!==row.id)]);
      setSelected(row);
      setCompose(false);
      setEditing(null);
      setNotice('Draft kept on this device for this visit. Nothing has been published.');
    }catch(failure){
      setError(failure.message);
    }finally{
      setBusy(false);
    }
  }

  return <section className="platform-page module-market community-market">
    {showHero&&<div className="community-hero">
      <div className="community-hero-copy">
        <strong>{heroTitle}</strong>
        <p>{heroCopy}</p>
      </div>
      <button type="button" className="primary-button community-post-button" onClick={openCompose}>
        <Icon name="plus" size={17}/>{capability.ready?`Post ${article(meta.singular)} ${meta.singular}`:`Preview ${article(meta.singular)} ${meta.singular}`}
      </button>
    </div>}

    {showDeveloperNotes&&<div className="community-dev-tools">
      {isEvent&&<button type="button" className="secondary-button" onClick={()=>onNavigate('Event Operations')}>Organiser inventory &amp; attendance</button>}
      {({job:'Job Operations',service:'Service Operations',learning:'Learning Operations'})[kind]&&<button type="button" className="secondary-button" onClick={()=>onNavigate(({job:'Job Operations',service:'Service Operations',learning:'Learning Operations'})[kind])}>Provider operations</button>}
    </div>}

    <WorkflowNotebook key={kind} module={kind}/>
    {showDeveloperNotes&&<BackendNotice capability={capability}/>}
    {linkId==='invalid'&&<p role="alert" className="auth-error">This listing link is invalid.</p>}
    {linkId&&linkId!=='invalid'&&!capability.ready&&!capability.loading&&<p role="alert" className="community-inline-note">This listing link is unavailable right now.</p>}
    {error&&<p role="alert" className="auth-error">{error}</p>}
    {notice&&<p role="status" className="success-notice">{notice}</p>}

    {dashboard?<OpportunityDashboard kind={kind} records={records} onChange={setRecords} onBrowse={()=>setDashboard(false)}/>:compose?<form className="module-form form-page community-form" key={editing?.id??'new'} onSubmit={save}>
      <div className="community-form-head">
        <h2>{composeTitle}</h2>
        <p>Listing details are public when published. Keep private identification, passwords and personal documents out of this form.</p>
      </div>
      <label>Title<input name="title" required minLength={3} maxLength={200} defaultValue={editing?.title}/></label>
      <label>{meta.organisation}<input name="organisation" maxLength={120} defaultValue={editing?.organisation}/></label>
      <div className="form-columns">
        <label>{categoryFieldLabel}
          <input name="category" list={`zammarket-${kind}-categories`} maxLength={100} defaultValue={editing?.category}/>
          {categoryDatalist.length>0&&<datalist id={`zammarket-${kind}-categories`}>{categoryDatalist.map(value=><option key={value} value={value}/>)}</datalist>}
        </label>
        <label>{meta.format}<select name="format" defaultValue={editing?.format||meta.formats[0]}>{meta.formats.map(value=><option key={value}>{value}</option>)}</select></label>
      </div>
      <label>{isEvent?'Venue, town or Online':'Town / area or Online'}<input name="location" required minLength={2} maxLength={200} defaultValue={editing?.location}/></label>
      {isEvent&&<div className="form-columns">
        <label>Starts (Zambia time)<input name="starts_at" required type="datetime-local" defaultValue={editing?.starts_at?new Date(new Date(editing.starts_at).getTime()+7200000).toISOString().slice(0,16):''}/></label>
        <label>Ends (Zambia time)<input name="ends_at" type="datetime-local" defaultValue={editing?.ends_at?new Date(new Date(editing.ends_at).getTime()+7200000).toISOString().slice(0,16):''}/></label>
      </div>}
      {isJob&&<label>Application deadline<input name="deadline" type="date" defaultValue={editing?.deadline??''}/></label>}
      <div className="form-columns">
        <label>{isJob?'Salary from (ZMW, optional)':isEvent?'Ticket price from (ZMW, optional)':'Price from (ZMW, optional)'}<input name="price" type="number" min="0" step="0.01" defaultValue={editing?.price??''}/></label>
        <label>{isJob?'Salary basis':'Price / fee basis'}<input name="price_unit" maxLength={40} placeholder={isJob?'per month':'per person / session / project'} defaultValue={editing?.price_unit||(isJob?'per month':isEvent?'per person':'per session / item')}/></label>
      </div>
      <label>Description<textarea name="description" required minLength={10} maxLength={6000} rows={5} defaultValue={editing?.description}/></label>
      <label>{meta.extra}<textarea name="extra" maxLength={3000} rows={3} defaultValue={editing?.extra}/></label>
      <label>Cover photo (optional)<input name="cover" type="file" accept="image/jpeg,image/png,image/webp"/><small>Up to 5 MB. Existing photos are retained; no automatic removal.</small></label>
      <label>Visibility
        <select name="status" defaultValue={editing?.status==='published'?'published':'draft'}>
          <option value="draft">Save private draft</option>
          <option value="published">Publish publicly</option>
        </select>
        <small>Published listings appear in Discover. Drafts stay private to you.</small>
      </label>
      {editing?.local_only?<div className="community-form-note"><p>This preview stays on this device for this visit and is not published.</p></div>:!user?<div className="community-form-note"><p>Sign in to publish your {meta.singular}. You can still review a private preview on this device.</p></div>:!capability.ready?<div className="community-form-note"><p>Posting online is unavailable right now. You can still review a private preview on this device.</p></div>:null}
      <div className="listing-actions community-form-actions">
        {(isEvent||opportunity||isService)&&<button type="button" className="secondary-button" disabled={busy} onClick={event=>{const form=event.currentTarget.form;if(form.reportValidity())previewEvent(form);}}>{editing?.local_only?'Update preview':'Preview draft'}</button>}
        {user&&capability.ready&&!editing?.local_only&&<button type="submit" className="primary-button" disabled={busy}>{busy?'Saving…':editing?'Save changes':'Save listing'}</button>}
        {!user&&<button type="button" className="primary-button" onClick={()=>onLogin?.()}>Sign in to publish</button>}
        <button type="button" className="text-button" onClick={()=>{setCompose(false);setEditing(null);}}>Cancel</button>
      </div>
    </form>:selected?<article className="form-page module-detail community-detail">
      <button type="button" className="back-button" onClick={backToBrowse}>← Back to {meta.title.toLowerCase()}</button>
      {selected.local_photos?.length>0&&<ImageGallery slides={selected.local_photos} title={selected.title}/>}
      {!(selected.local_photos?.length>0)&&selected.media_paths?.length>0&&<ImageGallery key={selected.id} slides={selected.media_paths.map(path=>({path,bucket:'marketplace-media'}))} title={selected.title}/>}
      {!(selected.local_photos?.length>0)&&!(selected.media_paths?.length>0)&&<div className="community-detail-placeholder"><Icon name={kindIcon} size={46}/><span>No photo supplied</span></div>}
      <div className="community-detail-actions">
        <button type="button" className="secondary-button" aria-pressed={savedIds.includes(selected.id)} onClick={()=>setSavedIds(ids=>ids.includes(selected.id)?ids.filter(id=>id!==selected.id):[...ids,selected.id].slice(-100))}>
          <Icon name="heart" size={16}/>{savedIds.includes(selected.id)?'Saved for this visit':'Save for this visit'}
        </button>
        {!selected.local_only&&selected.status==='published'&&<button type="button" className="text-button" onClick={()=>shareEntry(selected)}>Copy published listing link</button>}
      </div>
      <div className="community-detail-chips">
        {selected.local_only&&<span className="community-tag community-tag-draft">Private preview · not published</span>}
        <span className="community-tag">{selected.category||categoryFieldLabel}</span>
        {selected.format&&<span className="community-tag community-tag-soft">{selected.format}</span>}
        {!selected.local_only&&selected.status&&<span className="community-tag community-tag-soft">{selected.status}</span>}
      </div>
      <h2>{selected.title}</h2>
      <div className="community-detail-meta">
        <p><strong>{selected.organisation||(isService?'Local professional':isEvent?'Community organiser':'Community publisher')}</strong></p>
        <p><Icon name="pin" size={14}/> {selected.location||'Location not stated'}</p>
        {selected.starts_at&&<p><Icon name="calendar" size={14}/> {when(selected.starts_at)}{selected.ends_at?` – ${when(selected.ends_at)}`:''} (Zambia)</p>}
        {selected.deadline&&<p><Icon name="calendar" size={14}/> Apply by {selected.deadline}</p>}
      </div>
      <p className="community-detail-price">{priceText(selected)}</p>
      <p className="preserve-lines">{selected.description}</p>
      {selected.extra&&<p className="preserve-lines">{selected.extra}</p>}
      {!opportunity&&!selected.local_only&&onSeller&&<button type="button" className="text-button" onClick={()=>onSeller({id:selected.owner_id,name:selected.organisation||'Community member'})}>View {isService?'professional':'organiser / publisher'} profile →</button>}
      {user?.id===selected.owner_id&&<div className="listing-actions community-owner-actions">
        <button type="button" className="secondary-button" onClick={()=>{setEditing(selected);setCompose(true);}}>{selected.local_only?'Edit preview':'Edit listing'}</button>
        {!selected.local_only&&selected.status!=='closed'&&<button type="button" className="text-button" disabled={busy||!capability.ready} onClick={()=>archive(selected)}>{busy?'Closing…':'Close listing'}</button>}
        {selected.local_only&&<span className="muted">Only visible on this device for this visit.</span>}
      </div>}
      {isService&&<><PublicMemberCard item={selected} user={user} kind={kind} onSeller={onSeller}/><ServiceBookingPlanner key={selected.id} item={selected}/></>}
      {opportunity&&<><PublicMemberCard item={selected} user={user} kind={kind} onSeller={onSeller}/><OpportunityActions key={selected.id} kind={kind} item={selected} onKeep={row=>setRecords(rows=>[row,...rows])}/></>}
      {isEvent&&<EventTicketPlanner key={selected.id} event={selected}/>}
      <ModuleEnquiries entry={selected} user={user} ready={capability.ready&&!selected.local_only} onLogin={onLogin}/>
    </article>:<>
      {!capability.ready&&!previewItems.length?(
        capability.loading?<ListingSkeletons/>:<div className="community-unavailable" role="status">
          <span className="community-empty-icon"><Icon name={kindIcon} size={26}/></span>
          <h2>{pluralTitle} {kind==='learning'?'is':'are'} temporarily unavailable</h2>
          <p>We can&apos;t load {pluralLower} or accept new posts right now. You can still preview {article(meta.singular)} {meta.singular} on this device, or try again shortly.</p>
          <button type="button" className="secondary-button" onClick={capability.retry}>Try again</button>
        </div>
      ):<>
        <div className="community-toolbar">
          <div className="module-tabs community-tabs" role="group" aria-label={`${meta.title} views`}>
            <button type="button" aria-pressed={!mine&&!dashboard} onClick={showDiscover}>Discover</button>
            <button type="button" aria-pressed={mine} onClick={showMine}>{myLabels[meta.page]||`My ${meta.title}`}</button>
            {opportunity&&<button type="button" aria-pressed={dashboard} onClick={()=>{setDashboard(value=>!value);setSelected(null);setCompose(false);}}>{isJob?'Applicant dashboard':'Learning dashboard'} ({records.length})</button>}
          </div>
          <div className="community-toolbar-actions">
            <button type="button" className="community-saved-toggle" aria-pressed={onlySaved} onClick={toggleSavedView}>Saved for this visit ({savedIds.length})</button>
            <button type="button" className="text-button" onClick={reload} disabled={!capability.ready||busy}>Refresh</button>
          </div>
        </div>

        <div className="community-search-row">
          <div className="community-field">
            <Icon name="search" size={17}/>
            <input value={search} onChange={event=>setSearch(event.target.value)} aria-label={`Search ${pluralLower}`} placeholder={searchPlaceholder}/>
            {search&&<button type="button" className="community-field-clear" aria-label="Clear search" onClick={()=>setSearch('')}><Icon name="close" size={15}/></button>}
          </div>
          <div className="community-field">
            <Icon name="pin" size={17}/>
            <input value={location} onChange={event=>setLocation(event.target.value)} aria-label="Town or Online" placeholder="Town or Online"/>
            {location&&<button type="button" className="community-field-clear" aria-label="Clear location" onClick={()=>setLocation('')}><Icon name="close" size={15}/></button>}
          </div>
        </div>

        {(isService||isEvent)&&categoryRail.length>0&&<div className="community-category-section">
          <span className="community-category-label">Browse by {isEvent?'event category':'service category'}</span>
          <div className="community-category-rail" role="group" aria-label={categoryFieldLabel}>
            <button type="button" className="community-category-chip" aria-pressed={!selectedCategory} onClick={()=>setCategory('')}>All</button>
            {categoryRail.map(category=><button type="button" key={category} className="community-category-chip" aria-pressed={selectedCategory.toLowerCase()===category.toLowerCase()} onClick={()=>setCategory(category)}>{category}</button>)}
          </div>
        </div>}

        <FilterPanel label="Filters" count={filterCount}>
          <div className="listing-filters community-filter-fields">
            <label>{meta.format}
              <select value={format} onChange={event=>setFormat(event.target.value)}>
                <option value="">Any {meta.format.toLowerCase()}</option>
                {meta.formats.map(value=><option key={value}>{value}</option>)}
              </select>
            </label>
            <label>{categoryFieldLabel}
              <select value={selectedCategory} onChange={event=>setCategory(event.target.value)}>
                <option value="">All categories</option>
                {categoryOptions.map(value=><option key={value}>{value}</option>)}
              </select>
            </label>
            {showPriceFilters&&<>
              <label>{isJob?'Salary basis':'Fee basis'}
                <select value={basis} onChange={event=>setBasis(event.target.value)}>
                  <option value="">Any basis</option>
                  {[...new Set(allEntries.map(row=>row.price_unit).filter(Boolean))].map(value=><option key={value}>{value}</option>)}
                </select>
              </label>
              <label>Minimum ZMW<input type="number" min="0" inputMode="decimal" value={minimum} onChange={event=>setMinimum(event.target.value)}/></label>
              <label>Maximum ZMW<input type="number" min="0" inputMode="decimal" value={maximum} onChange={event=>setMaximum(event.target.value)}/></label>
              {kind==='learning'&&<label className="community-check-inline"><input type="checkbox" checked={free} onChange={event=>setFree(event.target.checked)}/> Free listings only</label>}
            </>}
            {isEvent&&<label>Event order
              <select value={eventSort} onChange={event=>setEventSort(event.target.value)}>
                <option value="soon">Soonest first</option>
                <option value="new">Recently posted</option>
              </select>
            </label>}
          </div>
          {showUpcoming&&<label className="community-check"><input type="checkbox" checked={upcoming} onChange={event=>setUpcoming(event.target.checked)}/> {isEvent?'Hide past events':'Hide past deadlines'}</label>}
          {isJob&&(minimum!==''||maximum!=='')&&!basis&&<p className="community-filter-error" role="alert">Choose a salary basis before comparing amounts.</p>}
        </FilterPanel>

        <div className="community-results-head">
          <p><strong>{filtered.length}</strong> {isEvent?(filtered.length===1?'event':'events'):isService?(filtered.length===1?'service':'services'):(filtered.length===1?'match':'matches')}{mine?' in your listings':''}{onlySaved?' saved':''}</p>
          {hasAnyQuery&&<button type="button" className="text-button" onClick={clearAll}>Clear all</button>}
        </div>

        {capability.ready&&loading?<ListingSkeletons/>:!filtered.length?(
          <div className="empty-state community-empty">
            <span className="community-empty-icon"><Icon name={onlySaved?'heart':kindIcon} size={26}/></span>
            {onlySaved?<>
              <h2>No saved {pluralLower} yet</h2>
              <p>Tap Save on any listing to keep it here for this visit.</p>
              <button type="button" className="secondary-button" onClick={()=>setOnlySaved(false)}>Browse all</button>
            </>:mine?<>
              <h2>{isService?'You haven’t posted any services yet':isEvent?'You haven’t created any events yet':`No ${pluralLower} yet`}</h2>
              <p>{isService?'Share what you do so local customers can find and contact you.':isEvent?'Share the details of your next event so people can discover it.':'Post your first listing to see it here.'}</p>
              <button type="button" className="primary-button" onClick={openCompose}>{capability.ready?`Post ${article(meta.singular)} ${meta.singular}`:`Preview ${article(meta.singular)} ${meta.singular}`}</button>
            </>:hasAnyQuery?<>
              <h2>No {pluralLower} match these filters</h2>
              <p>Try a different category, town or search term.</p>
              <button type="button" className="primary-button" onClick={clearAll}>Clear filters</button>
            </>:<>
              <h2>No {pluralLower} published yet</h2>
              <p>{isService?'Services from local professionals will appear here as they are posted. Be the first to share what you offer.':isEvent?'Events from local organisers will appear here as they are posted. Be the first to share what is coming up.':'New listings will appear here as they are posted.'}</p>
              <button type="button" className="primary-button" onClick={openCompose}>{capability.ready?'Get started':`Preview ${article(meta.singular)} ${meta.singular}`}</button>
            </>}
          </div>
        ):<div className="module-grid community-grid">
          {filtered.map(item=>{
            const badge=dateParts(item.starts_at);
            return <button type="button" className="community-card" key={item.id} onClick={()=>openEntry(item)}>
              <div className="community-card-media">
                {item.local_photos?.length>0
                  ?<ImageGallery slides={item.local_photos} title={item.title} compact/>
                  :item.media_paths?.[0]
                    ?<CommunityImage path={item.media_paths[0]} alt="" loading="lazy"/>
                    :<div className="community-card-placeholder"><Icon name={kindIcon} size={40}/></div>}
                {badge&&<span className="community-date-badge" aria-hidden="true"><strong>{badge.day}</strong><span>{badge.month}</span></span>}
                {item.local_only&&<span className="community-badge-draft">Private preview</span>}
              </div>
              <div className="community-card-body">
                <div className="community-card-tags">
                  <span className="community-tag">{item.category||categoryFieldLabel}</span>
                  {item.format&&<span className="community-tag community-tag-soft">{item.format}</span>}
                </div>
                <h2>{item.title}</h2>
                <p className="community-card-org">{item.organisation||(isService?'Local professional':isEvent?'Community organiser':isJob?'Employer':'Tutor / institution')}</p>
                <p className="community-card-meta"><Icon name="pin" size={14}/><span>{item.location||'Location not stated'}</span></p>
                {item.starts_at&&<p className="community-card-when"><Icon name="calendar" size={14}/><span>{when(item.starts_at)}</span></p>}
                {!item.starts_at&&item.deadline&&<p className="community-card-when"><Icon name="calendar" size={14}/><span>Apply by {item.deadline}</span></p>}
                <div className="community-card-footer">
                  <strong className="community-card-price">{priceText(item)}</strong>
                  <span className="community-card-link">View details <Icon name="arrow" size={14}/></span>
                </div>
              </div>
            </button>;
          })}
        </div>}

        {isService&&!mine&&!onlySaved&&<section className="community-related" aria-labelledby="community-related-title">
          <span className="eyebrow">OTHER DIRECTORIES</span>
          <h2 id="community-related-title">Looking for something else?</h2>
          <div className="community-related-grid">
            <button type="button" className="community-related-card" onClick={()=>onNavigate('Stays')}>
              <span className="community-related-icon"><Icon name="home" size={20}/></span>
              <span><strong>Accommodation &amp; stays</strong><small>Hotels, lodges and short-stay rooms</small></span>
              <Icon name="arrow" size={16}/>
            </button>
            <button type="button" className="community-related-card" onClick={()=>onNavigate('Logistics')}>
              <span className="community-related-icon"><Icon name="car" size={20}/></span>
              <span><strong>Transport &amp; logistics</strong><small>Freight, moving, truck hire and warehousing</small></span>
              <Icon name="arrow" size={16}/>
            </button>
          </div>
        </section>}
      </>}
    </>}
  </section>;
}

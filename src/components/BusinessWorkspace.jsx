import {showDeveloperNotes} from '../lib/devNotes';
import {workSystems} from '../lib/workSystems';
import {BusinessHoursPlanner} from './CommerceFoundations';
import SellerOperations from './SellerOperations';
import PersistentBusinessTools from './PersistentBusinessTools';
import {useEffect,useRef,useState} from 'react';
import {supabase,backendMode} from '../supabase';
import {businessPlanInput,publicBusinessPlan,businessSummary,workspaceKinds} from '../lib/businessFoundation';
import {businessTypeForKind,verificationLabel} from '../lib/businessSetup';
import {serviceTypeForOrg,serviceTypeLabel} from '../lib/serviceTypes';
import {useCommunityImage} from '../lib/useCommunityImage';
import {validatePhoto} from '../lib/listings';
import {Icon} from './Design';
import BusinessSetup from './BusinessSetup';
import BusinessVerificationStatus from './BusinessVerificationStatus';
const shortStatus=status=>status==='published'?'Live':status==='closed'?'Closed':'Draft';
function OrgLogo({path,name}){
 const url=useCommunityImage(path,'business-media');
 const initials=String(name||'ZN').split(/\s+/).slice(0,2).map(part=>part[0]).join('').toUpperCase()||'ZN';
 return <span className="business-hub-logo">{url?<img src={url} alt=""/>:<span>{initials}</span>}</span>;
}
function BusinessHub({user,orgs,orgError,error,stats,data,editOrgId,onOpen,onEdit,onEditOpened,onChanged,onNavigate}){
 return <section className="platform-page business-workspace">
  <div className="business-hub-head"><div><span className="eyebrow">BUSINESS ACCOUNT</span><h1>Your businesses</h1><p className="muted">One login. Every shop, workplace or personal seller profile you own.</p></div><button className="primary-button" onClick={()=>document.getElementById('business-setup')?.scrollIntoView({block:'start'})}>Create business profile</button></div>
  <BusinessVerificationStatus user={user}/>
  {orgError&&<p role="alert">{orgError}</p>}
  {error&&<p role="alert">{error}</p>}
  {orgs===null?<p role="status">Loading your businesses…</p>:orgs.length===0?<div className="setup-notice"><strong>No business profiles yet</strong><p>Create a shop, workplace or personal seller profile below. Everything starts as a private draft.</p></div>:<div className="business-hub-grid">{orgs.map(org=>{const type=businessTypeForKind(org.kind);const dashboard=serviceTypeLabel(serviceTypeForOrg(org),type.label);return <article className="business-hub-card" key={org.id}>
   <div className="business-hub-card-head"><OrgLogo path={org.logo_path} name={org.name}/><div><h2>{org.name}</h2><p>{dashboard}{org.location?` · ${org.location}`:''}</p></div></div>
   {org.description&&<p className="business-hub-description">{org.description.length>150?`${org.description.slice(0,150)}…`:org.description}</p>}
   <div className="business-hub-meta"><span className={org.status==='published'?'business-state business-state-live':'business-state'}>{shortStatus(org.status)}</span><span>{verificationLabel(org.verification_state)}</span></div>
   <div className="business-hub-actions"><button className="primary-button" onClick={()=>onOpen(org.id)}>Open workspace</button><button className="secondary-button" onClick={()=>onEdit(org.id)}>Edit details</button></div>
  </article>;})}</div>}
  {stats&&<section className="business-hub-account"><h2>Across your account</h2><div className="seller-stats">{[[stats.total,'Listings'],[stats.sold,'Sold'],[stats.unavailable,'Paused']].map(([value,label])=><article key={label}><strong>{value??'—'}</strong><span>{label}</span></article>)}</div></section>}
  <section><h2>Recent messages</h2>{data?.threads?.length?data.threads.map(thread=><button className="business-thread" key={thread.id} onClick={()=>onNavigate('Messages')}><Icon name="message" size={18}/>{thread.listing_title||'Product conversation'} →</button>):<p>{!data?'Loading…':data.threads===null?'Inbox unavailable.':'No messages yet.'}</p>}</section>
  <div id="business-setup"><BusinessSetup user={user} onNavigate={onNavigate} organisations={orgs} onChanged={onChanged} onEditOpened={onEditOpened} editId={editOrgId} showList={false}/></div>
 </section>;
}
export default function BusinessWorkspace({user,profile,ready,identityReady=false,onNavigate,onPostProduct}){
 const [data,setData]=useState(null);const [error,setError]=useState('');const [plan,setPlan]=useState(null);const [logo,setLogo]=useState('');const [branches,setBranches]=useState([]);const logoRef=useRef('');
 const [orgs,setOrgs]=useState(null);const [orgError,setOrgError]=useState('');const [orgRevision,setOrgRevision]=useState(0);const [activeOrgId,setActiveOrgId]=useState('');const [editOrgId,setEditOrgId]=useState('');
 useEffect(()=>()=>{if(logoRef.current)URL.revokeObjectURL(logoRef.current);},[]);
 useEffect(()=>{let active=true;setData(null);const listingFields=ready?`id,title,status,user_id,deleted_at,available_from,location,category${identityReady?',organisation_id':''}`:'id,title,status,user_id,location,category';let products=supabase.from(ready?'marketplace_listings':'listings').select(listingFields).eq('user_id',user.id);if(identityReady&&activeOrgId)products=products.eq('organisation_id',activeOrgId);const chatFields=identityReady?'id,listing_title,created_at,organisation_id':'id,listing_title,created_at';const chats=ready?supabase.from('conversations').select(chatFields).or(`buyer_id.eq.${user.id},seller_id.eq.${user.id}`).order('created_at',{ascending:false}).limit(5):Promise.resolve({data:[],error:null});Promise.all([products,chats]).then(([listings,threads])=>{if(!active)return;if(listings.error){setError('Catalogue summary is unavailable. Your records have not changed.');return;}const threadRows=(threads.data??[]).filter(row=>!identityReady||!activeOrgId||row.organisation_id===activeOrgId);setData({owner:user.id,organisationId:activeOrgId||'',items:listings.data??[],threads:threads.error?null:threadRows});setError(threads.error?'Product chats could not be loaded.':'' );}).catch(()=>{if(active)setError('Business summary is temporarily unavailable.');});return()=>{active=false;};},[user.id,ready,activeOrgId,identityReady]);
 useEffect(()=>{if(!user?.id)return;if(backendMode!=='staging'){setOrgs([]);setOrgError('');return;}let active=true;supabase.from('business_organisations').select('id,owner_id,kind,service_type,name,description,location,phone,whatsapp,public_email,show_phone,show_whatsapp,show_public_email,show_location,logo_path,status,verification_state,created_at').eq('owner_id',user.id).order('created_at',{ascending:false}).then(({data:rows,error:loadError})=>{if(!active)return;if(loadError){setOrgs([]);setOrgError('Business profiles could not be loaded. Refresh before retrying.');return;}setOrgs(rows??[]);setOrgError('');}).catch(()=>{if(active){setOrgs([]);setOrgError('Business profiles could not be loaded. Refresh before retrying.');}});return()=>{active=false;};},[user?.id,orgRevision]);
 const stats=data?.owner===user.id?businessSummary(data.items,user.id):null;const publicPlan=plan?publicBusinessPlan(plan):null;
 const fallbackOrg=profile?{id:'profile',name:profile.shop_name||'My business',kind:profile.account_type==='business'?'small_business':'personal',service_type:profile.account_type==='business'?'shop':'',location:profile.location||'',description:'',status:'',verification_state:''}:null;
 const activeOrg=activeOrgId?orgs?.find(row=>row.id===activeOrgId)??null:(backendMode!=='staging'?fallbackOrg:null);
 const openOrg=id=>{setActiveOrgId(id);setEditOrgId('');window.scrollTo({top:0});};
 const editOrg=id=>{setActiveOrgId('');setEditOrgId(id);setTimeout(()=>document.getElementById('business-setup')?.scrollIntoView({block:'start'}),0);};
 const refreshOrgs=()=>setOrgRevision(value=>value+1);
 async function chooseLogo(event){const file=event.target.files?.[0];event.target.value='';if(!file)return;try{if(file.size>2*1024*1024)throw new Error('Use a logo under 2 MB.');await validatePhoto(file);const next=URL.createObjectURL(file);if(logoRef.current)URL.revokeObjectURL(logoRef.current);logoRef.current=next;setLogo(next);}catch(failure){setError(failure.message);}}
 const liveTools=[['Profile','user','Account & contacts'],['My Listings','bag','My listings'],['Messages','message','Messages'],['Storefront','store','Storefront']];
 const serviceTools={
  shop:[['My Listings','bag','Products'],['Order Centre','briefcase','Orders'],['Messages','message','Enquiries'],['Storefront','store','Storefront'],['Profile','user','Account & contacts']],
  restaurant:[['Food Operations','food','Menu & orders'],['Messages','message','Enquiries'],['Storefront','store','Storefront'],['Profile','user','Account & contacts']],
  accommodation:[['Stays','home','Rooms & availability'],['Messages','message','Guest enquiries'],['Storefront','store','Storefront'],['Profile','user','Account & contacts']],
  services:[['Services','briefcase','Services'],['Messages','message','Enquiries'],['Storefront','store','Storefront'],['Profile','user','Account & contacts']],
  other:liveTools,
 };
const soonTools=[['Order Centre','Orders'],['Food Operations','Restaurant'],['Accommodation Operations','Hotel'],['Event Operations','Events'],['Delivery Operations','Delivery'],...Object.values(workSystems).map(system=>[system.page,String(system.title).replace(/ operations$/i,'')])];
if(!activeOrg) return <BusinessHub user={user} orgs={orgs} orgError={orgError} error={error} stats={stats} data={data} editOrgId={editOrgId} onOpen={openOrg} onEdit={editOrg} onEditOpened={()=>setEditOrgId('')} onChanged={refreshOrgs} onNavigate={onNavigate}/>;
const orgType=businessTypeForKind(activeOrg.kind);
const orgService=serviceTypeForOrg(activeOrg);
const tools=serviceTools[orgService]??liveTools;
const postProduct=()=>{if(activeOrg.id!=='profile'&&onPostProduct)onPostProduct(activeOrg.id,activeOrg.name);else onNavigate('Post');};
const primaryAction=orgService==='restaurant'?{label:'Open menu & orders',run:()=>onNavigate('Food Operations')}:orgService==='accommodation'?{label:'Manage rooms',run:()=>onNavigate('Stays')}:orgService==='services'?{label:'Offer a service',run:()=>onNavigate('Services')}:{label:'Post a product',run:postProduct};
const showProductStats=!orgService||orgService==='shop'||orgService==='other';
const overview=showProductStats?[[stats?.total,'Listings'],[stats?.sold,'Sold'],[stats?.unavailable,'Paused']]:[[shortStatus(activeOrg.status),'Profile'],[verificationLabel(activeOrg.verification_state),'Verification'],[data?.threads?.length??'—','Messages']];
return <section className="platform-page business-workspace">
{activeOrg.id!=='profile'&&<button className="back-button" onClick={()=>{setActiveOrgId('');setEditOrgId('');}}>← All businesses</button>}
<div className="business-workspace-head"><OrgLogo path={activeOrg.logo_path} name={activeOrg.name}/><div><span className="eyebrow">{serviceTypeLabel(orgService,orgType.label)}</span><h1>{activeOrg.name}</h1><p className="muted">{activeOrg.location||'No town yet'}{activeOrg.id!=='profile'?` · ${shortStatus(activeOrg.status)} · ${verificationLabel(activeOrg.verification_state)}`:''}</p></div>{activeOrg.id!=='profile'&&<button className="secondary-button" onClick={()=>editOrg(activeOrg.id)}>Edit details</button>}</div>
{activeOrg.description&&<p className="business-hub-description">{activeOrg.description}</p>}
<BusinessVerificationStatus user={user}/>
<h2 className="business-section-title">{showProductStats?'Across your account':'Business overview'}</h2>
<div className="seller-stats">{overview.map(([value,label])=><article key={label}><strong>{value??'—'}</strong><span>{label}</span></article>)}</div>
{error&&<p role="alert">{error}</p>}
<button className="primary-button" onClick={primaryAction.run}>{primaryAction.label}</button>
<div className="business-tool-grid">{tools.map(([page,icon,title])=><button key={page} onClick={()=>onNavigate(page)}><Icon name={icon} size={23}/><span><strong>{title}</strong></span><Icon name="arrow" size={16}/></button>)}</div>
<section><h2>Recent enquiries</h2>{data?.threads?.length?data.threads.map(thread=><button className="business-thread" key={thread.id} onClick={()=>onNavigate('Messages')}><Icon name="message" size={18}/>{thread.listing_title||'Product conversation'} →</button>):<p>{!data?'Loading…':data.threads===null?'Inbox unavailable.':'No enquiries yet.'}</p>}</section>
{showDeveloperNotes&&<section><h2>Coming soon</h2><div className="campus-tiles">{soonTools.map(([page,title])=><button key={page} type="button" className="campus-tile" onClick={()=>onNavigate(page)}>{title}</button>)}</div></section>}
{showDeveloperNotes&&<><SellerOperations user={user} items={data?.owner===user.id?data.items:[]} loaded={data?.owner===user.id} onNavigate={onNavigate}/><details className="business-advanced-drafts"><summary>Advanced drafts: branches, stays and logistics</summary><PersistentBusinessTools user={user}/></details><BusinessHoursPlanner/><button className="text-button" onClick={()=>onNavigate('Control Centre')}>Control Centre access requirements →</button><details className="business-plan-editor"><summary>Plan a personal, small-business or company workspace</summary><div className="setup-notice"><strong>Local plan — not a public business profile</strong><p>Nothing here is saved or published. Use Account & public contacts for your existing saved profile. Branches and staff permissions require separate backend approval.</p></div><div className="workspace-columns"><form className="module-form" onSubmit={event=>{event.preventDefault();try{setPlan(businessPlanInput(Object.fromEntries(new FormData(event.currentTarget)),user.email));setError('');}catch(failure){setError(failure.message);}}}><label>Workspace type<select name="kind" defaultValue={profile?.account_type==='business'?'small_business':'personal'}>{Object.entries(workspaceKinds).map(([value,label])=><option value={value} key={value}>{label}</option>)}</select></label><label>Name<input name="name" required minLength={3} maxLength={100} defaultValue={profile?.shop_name}/></label><label>Description<textarea name="description" required minLength={10} maxLength={3000}/></label>{[['location','Town / business area'],['phone','Public phone'],['whatsapp','Public WhatsApp'],['public_email','Public email — different from login']].map(([key,label])=><div key={key}><label>{label}<input name={key} type={key==='public_email'?'email':'text'} maxLength={key==='public_email'?254:key==='location'?200:18} defaultValue={profile?.[`show_${key}`]?profile?.[key]:''}/></label><label className="consent-row"><input type="checkbox" name={`show_${key}`} defaultChecked={!!profile?.[`show_${key}`]}/> Show in local public preview</label></div>)}<label>Optional logo preview (2 MB max)<input type="file" accept="image/jpeg,image/png,image/webp" onChange={chooseLogo}/></label><button className="secondary-button">Review business plan</button></form><aside className="tool-preview"><span className="service-state">Not published</span>{logo&&<img className="business-logo" src={logo} alt="Local business logo preview"/>}<h3>{publicPlan?.name||'Your business preview'}</h3>{publicPlan?<><p>{workspaceKinds[publicPlan.kind]}</p><p className="preserve-lines">{publicPlan.description}</p>{['location','phone','whatsapp','public_email'].map(key=>publicPlan[key]&&<p key={key}>{publicPlan[key]}</p>)}</>:<p>Review your plan to see only the contacts you chose to show.</p>}<button disabled>Publish company profile — unavailable</button></aside></div><h3>Branches and team planning</h3><form className="listing-filters" onSubmit={event=>{event.preventDefault();const values=Object.fromEntries(new FormData(event.currentTarget));setBranches(rows=>[...rows,{name:values.name.trim(),location:values.location.trim()}]);event.currentTarget.reset();}}><label>Branch name<input name="name" required maxLength={100}/></label><label>Town / area<input name="location" required maxLength={200}/></label><button disabled={branches.length>=10}>Add local branch plan</button></form>{branches.map((branch,index)=><p key={index}>{branch.name} · {branch.location} · Not published</p>)}<p>Future roles: owner, manager, catalogue editor, enquiry responder and analyst. No employees are added, invited or granted access here.</p></details></>}
</section>;
}

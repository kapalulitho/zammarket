import {useEffect,useState} from 'react';
import {supabase} from '../supabase';
import {businessTypeForKind, verificationLabel} from '../lib/businessSetup';
import {useScopedSearch} from '../lib/useScopedSearch';

// Shops come from the approved business directory, not from a separate storefront
// table: one business identity, one place to manage it.
export default function Storefronts({user,onSeller,onNavigate,onOpenStore,search=''}){
  const [publicShops,setPublicShops]=useState([]);
  const [storefrontInfo,setStorefrontInfo]=useState({});
  const [own,setOwn]=useState([]);
  const [error,setError]=useState('');
  const [loaded,setLoaded]=useState(false);
  const [directorySearch,setDirectorySearch]=useScopedSearch(search,'Shops');

  useEffect(()=>{
    let active=true;
    const directory=supabase.from('public_business_profiles').select('*').order('name',{ascending:true}).limit(60);
    // A published storefront contributes its own address. Until the storefront
    // update exists on this deployment the request fails quietly and the
    // directory still opens each business profile as before.
    const storefronts=supabase.from('public_storefronts').select('organisation_id,slug,cover_url,logo_url').limit(120).then(result=>result.error?{data:[],error:null}:result).catch(()=>({data:[],error:null}));
    const mine=user?.id?supabase.from('business_organisations').select('id,owner_id,kind,name,description,location,logo_path,status,verification_state,created_at').eq('owner_id',user.id).order('created_at',{ascending:false}).limit(20):Promise.resolve({data:[],error:null});
    Promise.all([directory,storefronts,mine]).then(([published,stores,owned])=>{
      if(!active)return;
      if(published.error&&owned.error)throw published.error;
      setPublicShops(published.data??[]);
      setStorefrontInfo(Object.fromEntries((stores.data??[]).filter(row=>row.organisation_id).map(row=>[row.organisation_id,row])));
      setOwn(owned.data??[]);
      setError('');
    }).catch(()=>{if(active)setError('Businesses could not be loaded right now.');}).finally(()=>{if(active)setLoaded(true);});
    return()=>{active=false;};
  },[user?.id]);

  const publishedIds=new Set(publicShops.map(row=>row.id));
  const draftCount=own.filter(row=>!publishedIds.has(row.id)).length;
  const all=[...own.filter(row=>!publishedIds.has(row.id)),...publicShops];
  const term=directorySearch.trim().toLowerCase();
  const matches=all.filter(row=>[row.name,row.location,row.description].join(' ').toLowerCase().includes(term));

  return <section className="platform-page business-directory">
    <span className="eyebrow">LOCAL PEOPLE. REAL BUSINESSES.</span>
    <h1>Local shops and workplaces</h1>
    {error&&<p role="alert">{error}</p>}
    <div className="listing-filters"><label>Find a shop or workplace<input value={directorySearch} onChange={event=>setDirectorySearch(event.target.value)} placeholder="Name, town or what they offer"/></label>{directorySearch&&<button className="text-button" onClick={()=>setDirectorySearch('')}>Clear search</button>}</div>
    <div className="business-directory-actions">
      <button className="primary-button" onClick={()=>onNavigate?.('Business')}>{user?(draftCount?'Manage your businesses':'Open a shop or workplace'):'Sign in to open a business'}</button>
      {user&&<button className="secondary-button" onClick={()=>onNavigate?.('Storefront')}>Design a storefront</button>}
      {user&&<span className="muted">{own.length} owned · {draftCount} waiting for review · {own.length-draftCount} live</span>}
    </div>
    {!loaded?<p role="status">Loading businesses…</p>:matches.length?<div className="module-grid">{matches.map(row=>{
      const type=businessTypeForKind(row.kind);
      const live=publishedIds.has(row.id);
      const info=storefrontInfo[row.id];
      const storefrontSlug=live?(info?.slug||''):'';
      const cover=info?.cover_url||'';
      const logo=info?.logo_url||'';
      const initials=(row.name||'').split(/\s+/).slice(0,2).map(part=>part[0]).join('').toUpperCase();
      return <button className="module-card shop-card" key={row.id} onClick={()=>storefrontSlug?onOpenStore?.(storefrontSlug):live?onSeller?.({id:row.owner_id,name:row.name}):onNavigate?.('Business')}>
        <span className={`shop-card-cover${cover?' has-image':''}`} style={cover?{backgroundImage:`url(${cover})`}:undefined} aria-hidden="true">
          {!cover&&(logo?<img src={logo} alt=""/>:<span>{initials||'ZN'}</span>)}
        </span>
        <span className="shop-card-kind">{type.label}</span>
        <h2>{row.name}</h2>
        <p>{row.location||'Location not shared'}</p>
        {row.description&&<small>{row.description.length>110?`${row.description.slice(0,110)}…`:row.description}</small>}
        <span className={live?'shop-badge shop-badge-live':'shop-badge'}>{live?'Live':'Draft — waiting for review'}</span>
        {row.verification_state&&row.verification_state!=='unverified'&&<span className="verification-chip">{verificationLabel(row.verification_state)}</span>}
        {storefrontSlug&&<span className="shop-storefront-line">Open storefront · /store/{storefrontSlug}</span>}
      </button>;
    })}</div>:<div className="setup-notice"><strong>{term?'No business matches that search':'No businesses are live yet'}</strong><p>{term?'Try a different name or town.':user?'Create your shop or workplace and an administrator can approve it for the public directory.':'Sign in to create the first shop or workplace on this marketplace.'}</p>{!term&&user&&<button className="secondary-button" onClick={()=>onNavigate?.('Business')}>Create your business</button>}</div>}
  </section>;
}

import {useEffect,useState} from 'react';
import {supabase, backendMode} from '../supabase';
import {useCommunityImage} from '../lib/useCommunityImage';
import {money} from '../lib/listings';
import {productLink} from '../lib/productLinks';
import {Icon} from './Design';
import ProductCard from './ProductCard';
const homeDestinations=[['Shop','Explore','bag'],['Food','Food','food'],['Delivery','Delivery','car'],['Jobs','Jobs','briefcase'],['Accommodation','Stays','home'],['Events','Events','calendar'],['Services','Services','user'],['More','More','grid']];
export function HomeDestinations({onNavigate}){return <section className="home-destinations"><div className="section-heading"><div><h2>Explore ZamNexus</h2></div><button className="text-button" onClick={()=>onNavigate('More')}>View all →</button></div><div className="destination-grid">{homeDestinations.map(([label,page,icon],index)=><button key={page} className={`destination destination-${index}`} onClick={()=>onNavigate(page)} aria-label={`Open ${label}`}><span><Icon name={icon} size={27}/></span><strong>{label}</strong></button>)}</div></section>;}
export function LocalBusinessPreview({onNavigate,onSeller}){
 const [shops,setShops]=useState([]);const [error,setError]=useState('');
 useEffect(()=>{let active=true;supabase.from('public_business_profiles').select('*').order('name',{ascending:true}).limit(3).then(({data,error:failure})=>{if(!active)return;if(failure)throw failure;setShops(data??[]);}).catch(()=>{if(active)setError('Businesses could not be loaded.');});return()=>{active=false;};},[]);
 return <section className="local-business-section"><div className="section-heading"><div><h2>Local businesses</h2></div><button className="text-button" onClick={()=>onNavigate('Shops')}>Explore shops →</button></div>{error?<p role="alert">{error}</p>:shops.length?<div className="module-grid">{shops.map(shop=><button className="module-card" key={shop.id} onClick={()=>onSeller({id:shop.owner_id,name:shop.name})}><ShopLogo path={shop.logo_path}/><h3>{shop.name}</h3><p>{shop.location||'Location not shared'}</p></button>)}</div>:<div className="business-invitation"><Icon name="store" size={35}/><div><h3>Have something to sell?</h3><p>Open your shop or workplace on ZamNexus and reach local customers. An administrator reviews each business before it appears publicly.</p></div><button className="primary-button" onClick={()=>onNavigate('Business')}>Open your shop</button></div>}</section>;
}
function ShopLogo({path}){const url=useCommunityImage(path,'business-media');return url?<img src={url} alt="" loading="lazy"/>:null;}
function BusinessLogo({path,name}){const url=useCommunityImage(path,'business-media');const initials=String(name||'Business').split(/\s+/).filter(Boolean).slice(0,2).map(part=>part[0]).join('').toUpperCase();return <span className="welcome-business-logo">{url?<img src={url} alt="" loading="lazy"/>:<span aria-hidden="true">{initials}</span>}</span>;}
export function WelcomeLive({onNavigate}){
 const [items,setItems]=useState([]);const [shops,setShops]=useState([]);
 useEffect(()=>{let active=true;
  const listings=supabase.from('marketplace_listings').select('id,title,price,category,location,seller_name,image_url,image_urls,created_at,deleted_at').is('deleted_at',null).order('created_at',{ascending:false}).limit(4);
  const businesses=backendMode==='staging'?supabase.from('public_business_profiles').select('id,owner_id,name,location,logo_path,kind,verification_state').order('name',{ascending:true}).limit(4):Promise.resolve({data:[],error:null});
  Promise.allSettled([listings,businesses]).then(([listingResult,businessResult])=>{if(!active)return;if(listingResult.status==='fulfilled'&&!listingResult.value.error)setItems(listingResult.value.data??[]);if(businessResult.status==='fulfilled'&&!businessResult.value.error)setShops(businessResult.value.data??[]);});
  return()=>{active=false;};},[]);
 if(!items.length&&!shops.length)return null;
 const openBusiness=shop=>{if(!shop.owner_id){onNavigate('Shops');return;}try{sessionStorage.setItem('zammarket_seller',JSON.stringify({id:shop.owner_id,name:shop.name}));}catch{}onNavigate('/seller');};
 return <section className="welcome-live" aria-labelledby="welcome-live-title">
  <div className="section-heading"><div><span className="eyebrow">FRESH ON ZAMNEXUS</span><h2 id="welcome-live-title">New around you</h2></div><button className="text-button" onClick={()=>onNavigate('Explore')}>Browse everything <Icon name="arrow" size={15}/></button></div>
  {items.length>0&&<div className="product-grid welcome-live-grid">{items.map(item=><ProductCard key={item.id} product={item} onOpen={product=>onNavigate(productLink(product.id))} formatMoney={money}/>)}</div>}
  {shops.length>0&&<><div className="welcome-live-subhead"><h3>Local businesses</h3><button className="text-button" onClick={()=>onNavigate('Shops')}>All shops <Icon name="arrow" size={15}/></button></div><div className="welcome-business-grid">{shops.map(shop=><button type="button" className="welcome-business-card" key={shop.id} onClick={()=>openBusiness(shop)}><BusinessLogo path={shop.logo_path} name={shop.name}/><span className="welcome-business-copy"><strong>{shop.name}</strong><small>{shop.location||'Local business'} · Verified</small></span><Icon name="arrow" size={17}/></button>)}</div></>}
 </section>;
}
export function PlannedVertical({name,onNavigate}){return <section className="form-page centered-page"><span className="eyebrow">ZAMNEXUS {name.toUpperCase()}</span><h1>{name} is planned.</h1><p>{name==='Delivery'?'For current product purchases, agree collection or seller-arranged delivery directly with the seller. Courier booking and tracking are not active.':`Dedicated ${name.toLowerCase()} discovery and transactions are not active yet. No offers, providers or prices have been invented.`}</p><button className="primary-button" onClick={()=>onNavigate('Explore')}>Explore products</button></section>;}

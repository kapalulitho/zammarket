import {useEffect,useState} from 'react';
import {supabase} from '../supabase';
export default function useExpansionBackend(module){
 const [state,setState]=useState({loading:true,ready:false,error:''});const [revision,setRevision]=useState(0);
 useEffect(()=>{let active=true;
  // The shared probe reports which expansion modules are installed. Asking it
  // first keeps an un-applied module from firing a request that cannot exist.
  const probe=async()=>{
   const shared=await supabase.rpc('stage3_capabilities');
   if(shared.error)throw shared.error;
   if(shared.data?.[module]!==true)return {data:null,error:null};
   return supabase.rpc(module==='property'?'property_capabilities':'delivery_capabilities');
  };
  probe().then(({data,error})=>{if(!active)return;if(error){setState({loading:false,ready:false,error:['PGRST202','42883'].includes(error.code)?'':'Backend availability could not be checked. Try again when connected.'});return;}setState({loading:false,ready:!!data&&data.version===1&&data.private_data===true&&(module==='property'?data.private_images===true&&data.saved_private===true:data.planning_only===true&&data.bookings===false&&data.payments===false),error:''});}).catch(()=>{if(active)setState({loading:false,ready:false,error:'Connection unavailable. Your previews have not been submitted.'});});return()=>{active=false;};},[module,revision]);
 return {...state,retry:()=>setRevision(value=>value+1)};
}

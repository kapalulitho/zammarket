import {useEffect,useRef,useState} from 'react';
import {Icon} from './Design';

// A compact scope picker for the header search. The native select opened an
// operating-system list that could cover most of the screen, so this keeps the
// same choices in a bounded, scrollable panel.
export default function SearchScopeMenu({value,options,onChange}){
  const [open,setOpen]=useState(false);
  const wrap=useRef(null);
  const trigger=useRef(null);
  const current=options.find(([key])=>key===value)||options[0];

  useEffect(()=>{
    if(!open)return;
    const closeOutside=event=>{if(wrap.current&&!wrap.current.contains(event.target))setOpen(false);};
    const closeOnEscape=event=>{if(event.key==='Escape'){setOpen(false);trigger.current?.focus();}};
    document.addEventListener('pointerdown',closeOutside);
    document.addEventListener('keydown',closeOnEscape);
    return()=>{
      document.removeEventListener('pointerdown',closeOutside);
      document.removeEventListener('keydown',closeOnEscape);
    };
  },[open]);

  return <div className="search-scope" ref={wrap}>
    <button
      ref={trigger}
      type="button"
      className="search-scope-trigger"
      aria-haspopup="menu"
      aria-expanded={open}
      aria-label={`Search section: ${current?.[1]||'Here'}`}
      onClick={()=>setOpen(open=>!open)}
    >
      <span>{current?.[1]||'Here'}</span>
      <Icon name="arrow" size={12} className="search-scope-caret"/>
    </button>
    {open&&<div className="search-scope-panel" role="menu" aria-label="Search section">
      {options.map(([key,label])=><button
        key={key}
        type="button"
        role="menuitemradio"
        aria-checked={key===value}
        className={key===value?'is-active':undefined}
        onClick={()=>{onChange(key);setOpen(false);trigger.current?.focus();}}
      >
        <span>{label}</span>
        {key===value&&<Icon name="check" size={14}/>}
      </button>)}
    </div>}
  </div>;
}

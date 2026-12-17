import {Icon} from './Design';
// Keeps filters tucked away behind one "Filters" button so results come first.
export default function FilterPanel({children,label='Filter',count=0}){
  return <details className="filter-panel">
    <summary>
      <Icon name="menu" size={18}/>
      <span>{label}</span>
      {count>0&&<span className="filter-count">{count}</span>}
    </summary>
    {children}
  </details>;
}

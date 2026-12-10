import {Icon} from './Design';
// First step of posting: say what you are posting. Each choice opens the right place.
const options=[
  ['Product','bag','Sell an item','Explore'],
  ['Food','food','Menu or meals','Food'],
  ['Service','user','Offer a professional service','Services'],
  ['Property','home','Sell or rent property','Property'],
  ['Accommodation','home','Rooms and stays','Stays'],
  ['Event','calendar','Publish an event','Events'],
  ['Job','briefcase','Advertise a vacancy','Jobs'],
  ['Agriculture','box','Produce, livestock or inputs','Agriculture'],
  ['Digital','laptop','Software, templates or courses','Digital'],
  ['Logistics','car','Freight, moving or warehousing','Logistics'],
  ['Learning','book','A course, tutoring or training','Learning'],
];
export default function PostChooser({onProduct,onNavigate}){
  return <div className="hub-grid">{options.map(([label,icon,text,page])=><button type="button" className="hub-card" key={label} onClick={()=>page==='Explore'?onProduct():onNavigate(page)}>
    <span className="hub-icon"><Icon name={icon} size={22}/></span>
    <span className="hub-text"><strong>{label}</strong><small>{text}</small></span></button>)}</div>;
}

export const THEME_KEY='zammarket.theme';
let memoryPreference='system';
// One official palette (Midnight Navy, Soft Grey, Champagne Gold, White).
// Light and dark are the same system; older "warm"/"sage" preferences fall
// back to light rather than restoring a palette the product no longer uses.
export function resolveTheme(preference,systemDark=false){return preference==='dark'||(preference!=='light'&&systemDark)?'dark':'light';}
export function themePreference(){try{const stored=localStorage.getItem(THEME_KEY);return ['light','dark','system'].includes(stored)?stored:memoryPreference;}catch{return memoryPreference;}}
export function applyTheme(){
  const theme=resolveTheme(themePreference(),window.matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.dataset.theme=theme;
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content',theme==='dark'?'#0B1220':'#F3F5F8');
}
export function setThemePreference(value){
  if(!['light','dark','system'].includes(value))return;
  memoryPreference=value;try{localStorage.setItem(THEME_KEY,value);}catch{/* Theme still works in memory when storage is blocked. */}
  applyTheme();window.dispatchEvent(new Event('zammarket-theme'));
}
export function subscribeTheme(callback){
  const media=window.matchMedia('(prefers-color-scheme: dark)');
  const changed=()=>{applyTheme();callback();};
  const stored=event=>{if(event.key===THEME_KEY||event.key===null)changed();};
  window.addEventListener('zammarket-theme',changed);window.addEventListener('storage',stored);media.addEventListener('change',changed);
  return()=>{window.removeEventListener('zammarket-theme',changed);window.removeEventListener('storage',stored);media.removeEventListener('change',changed);};
}

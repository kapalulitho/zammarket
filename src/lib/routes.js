import { useSyncExternalStore } from 'react';

export const pagePaths = {History:'/history','Revenue Operations':'/revenue-operations','Secure Operations':'/secure-operations','Control Centre':'/control','Digital Library':'/digital-library','Accommodation Operations':'/accommodation-operations','Event Operations':'/event-operations','Job Operations':'/job-operations','Property Operations':'/property-operations','Logistics Operations':'/logistics-operations','Learning Operations':'/learning-operations','Agriculture Operations':'/agriculture-operations','Service Operations':'/service-operations','Digital Operations':'/digital-operations','Order Centre':'/order-centre','Food Operations':'/food-operations','Delivery Operations':'/delivery-operations',Workspace:'/workspace',Safety:'/safety',Home:'/home',Explore:'/explore',More:'/more',Agriculture:'/agriculture',Digital:'/digital-products',Services:'/services',Events:'/events',Jobs:'/jobs',Learning:'/learning',Directory:'/directory',Delivery:'/delivery',Food:'/food',Stays:'/stays',Logistics:'/logistics',Property:'/property',Shops:'/shops',Storefront:'/storefront',Inventory:'/inventory',Promotions:'/promotions',Notifications:'/notifications',Enquiries:'/enquiries',Compare:'/compare',Saved:'/saved',Post:'/post',Messages:'/messages',Cart:'/cart',Orders:'/orders',Business:'/business',Profile:'/profile','My Listings':'/my-listings','My Activity':'/my-activity',Account:'/account',Seller:'/seller',Campuses:'/campuses',Advertise:'/advertise'};
// Retired administration URLs are rewritten in the address bar before the
// authentication boundary runs, so a guest lands on /control rather than being
// asked to sign in for a dead /admin URL.
export function canonicalPath(path) {
  const value = String(path ?? '');
  return value === '/admin' || value === '/admin-review' ? '/control' : value;
}
export function pageFromPath(path) {
  // The old /categories screen is retired. Every discovery link now opens the
  // single Explore experience, and existing bookmarks follow the same route.
  if (path === '/categories') return 'Explore';
  // The two legacy administration surfaces are retired. Keep old bookmarks
  // working by opening the single owner-only Control Centre instead.
  if (path === '/admin' || path === '/admin-review') return 'Control Centre';
  const clean = path.length > 1 ? path.replace(/\/+$/, '') : path;
  // Public shop and stay pages belong to their marketplace section, so the
  // navigation stays highlighted while the detail page is open.
  if (/^\/stay\/[a-z0-9][a-z0-9-]{2,79}$/.test(clean)) return 'Stays';
  if (/^\/store\/[a-z0-9][a-z0-9-]{2,79}$/.test(clean)) return 'Shops';
  return Object.keys(pagePaths).find(page => pagePaths[page] === path) ?? 'Home';
}
// A storefront or stay address is a real, shareable page rather than a query
// string, so a link sent through WhatsApp opens the same thing for everyone.
export function detailFromPath(path) {
  const clean = String(path || '').replace(/\/+$/, '') || '/';
  const match = clean.match(/^\/(stay|store)\/([a-z0-9][a-z0-9-]{2,79})$/);
  if (!match) return null;
  return { kind: match[1] === 'stay' ? 'stay' : 'store', slug: match[2] };
}
export function authPath(path) {return ['/', '/signin', '/create-account'].includes(path);}
export function browsePath(path) {return ['/home','/explore','/categories','/more','/services','/agriculture','/digital-products','/events','/jobs','/learning','/directory','/delivery','/food','/property','/stays','/logistics','/shops','/compare','/campuses','/advertise','/safety','/seller'].includes(path);}
export function publicPath(path) {return authPath(path) || browsePath(path) || !!detailFromPath(path);}
export function navigate(path, replace = false) {
  if (window.location.pathname === path && !window.location.search && !window.location.hash) return;
  window.history[replace ? 'replaceState' : 'pushState']({},'',path);
  window.dispatchEvent(new PopStateEvent('popstate'));
  window.scrollTo({top:0,behavior:'auto'});
}
const subscribe = callback => {
  window.addEventListener('popstate',callback);
  return () => window.removeEventListener('popstate',callback);
};
export function usePath() {
  return useSyncExternalStore(subscribe,() => window.location.pathname,() => '/');
}

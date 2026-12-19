import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import StorefrontView from './StorefrontView';
import { Icon } from './Design';
import { applySeo, routeMetadata, storefrontMetadata } from '../lib/seo';

export default function PublicStorefront({
  slug, user, onLogin, onNavigate, onOpenProduct, onConversation, savedIds, onToggleSave, savingLike,
}) {
  const [storefront, setStorefront] = useState(null);
  const [collections, setCollections] = useState([]);
  const [products, setProducts] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [contactBusy, setContactBusy] = useState(false);
  const [contactError, setContactError] = useState('');

  useEffect(() => {
    let active = true;
    setLoading(true); setError(''); setStorefront(null); setCollections([]); setProducts([]);
    supabase.from('public_storefronts').select('*').eq('slug', slug).maybeSingle()
      .then(async ({ data, error: failure }) => {
        if (!active) return;
        if (failure) throw failure;
        if (!data) { setError('This storefront is no longer available.'); return; }
        setStorefront(data);
        const [collectionResult, productResult] = await Promise.all([
          supabase.from('public_storefront_collections').select('*').eq('storefront_id', data.id).order('sort_order', { ascending: true }),
          supabase.from('listings')
            .select('id,user_id,seller_id,title,price,category,location,image_url,image_urls,condition,status,created_at,deleted_at')
            .eq('user_id', data.owner_id).eq('status', 'active')
            .order('created_at', { ascending: false }).limit(96),
        ]);
        if (!active) return;
        if (collectionResult.error) throw collectionResult.error;
        if (productResult.error) throw productResult.error;
        setCollections(collectionResult.data ?? []);
        setProducts((productResult.data ?? []).filter(product => !product.deleted_at));
        supabase.rpc('record_storefront_event', { p_slug: slug, p_event: 'view' }).then(() => {}, () => {});
      }).catch(() => { if (active) setError('This storefront could not be loaded right now.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [slug]);

  useEffect(() => {
    if (storefront) {
      applySeo(storefrontMetadata(storefront, slug));
    } else if (!loading) {
      applySeo({ ...routeMetadata(window.location.pathname), robots: 'noindex,nofollow' });
    }
  }, [storefront, loading, slug]);

  function openProduct(product) {
    supabase.rpc('record_storefront_event', {
      p_slug: slug, p_event: 'product_click', p_listing_id: String(product.id),
    }).then(() => {}, () => {});
    onOpenProduct?.(product);
  }

  async function contactBusiness() {
    if (!user) { onLogin?.({ action: 'message', label: 'contact this business' }); return; }
    if (storefront?.owner_id === user.id) { setContactError('This is your own storefront. Open the editor to make changes.'); return; }
    setContactBusy(true); setContactError('');
    try {
      supabase.rpc('record_storefront_event', { p_slug: slug, p_event: 'contact' }).then(() => {}, () => {});
      const { data, error: failure } = await supabase.rpc('start_storefront_conversation', { p_slug: slug });
      if (failure) throw failure;
      onConversation?.(data);
    } catch (failure) {
      setContactError(failure?.message || 'The conversation could not be started. Refresh before retrying.');
    } finally {
      setContactBusy(false);
    }
  }

  if (loading) return <section className="platform-page"><p role="status">Opening this storefront…</p></section>;
  if (error || !storefront) {
    return (
      <section className="platform-page">
        <button className="back-button" onClick={() => onNavigate?.('Shops')}>← Back to shops</button>
        <div className="empty-state"><Icon name="store" size={44} /><h1>Storefront not available</h1><p>{error || 'This business storefront may have been unpublished.'}</p><button className="primary-button" onClick={() => onNavigate?.('Shops')}>Browse the business directory</button></div>
      </section>
    );
  }

  return (
    <section className="platform-page storefront-page">
      {contactError && <p role="alert">{contactError}</p>}
      <StorefrontView
        storefront={storefront}
        products={products}
        collections={collections}
        onOpenProduct={openProduct}
        onContact={contactBusiness}
        onBack={() => onNavigate?.('Shops')}
        savedIds={savedIds}
        onToggleSave={onToggleSave}
        savingLike={savingLike}
      />
      {contactBusy && <p role="status" className="muted">Opening a conversation with the business…</p>}
    </section>
  );
}

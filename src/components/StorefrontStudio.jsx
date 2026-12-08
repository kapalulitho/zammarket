import { useEffect, useMemo, useState } from 'react';
import { supabase } from '../supabase';
import { Icon } from './Design';
import StorefrontView from './StorefrontView';
import { uploadPublicImage } from '../lib/publicMedia';
import { money } from '../lib/listings';
import {
  storefrontTemplates, storefrontThemes, sectionTypes, templateFor,
  sectionLabel, defaultSections, makeSection, cleanStorefrontPayload,
  newStorefrontDraft, draftFromRow, storefrontPath, storefrontCategories,
} from '../lib/storefronts';

const emptyAnalytics = { products: 0, views_30d: 0, product_clicks_30d: 0, contacts_30d: 0 };

function ProductPicker({ products, selected, onToggle, limit = 24 }) {
  const [term, setTerm] = useState('');
  const chosen = new Set((selected || []).map(String));
  const visible = products.filter(product => {
    const text = `${product.title || ''} ${product.category || ''} ${product.location || ''}`.toLowerCase();
    return text.includes(term.trim().toLowerCase());
  }).slice(0, 60);

  if (!products.length) {
    return <p className="muted">Add a product from your shop first. Storefronts show the products you already sell — nothing is duplicated.</p>;
  }

  return (
    <div className="studio-picker">
      <label className="studio-picker-search">Find a product<input value={term} onChange={event => setTerm(event.target.value)} placeholder="Name, category or town" /></label>
      <p className="muted">{chosen.size} of {limit} selected</p>
      <div className="studio-product-list">
        {visible.map(product => {
          const checked = chosen.has(String(product.id));
          return (
            <label className={`studio-product${checked ? ' is-selected' : ''}`} key={product.id}>
              <input type="checkbox" checked={checked} onChange={() => onToggle(product.id)} />
              {product.image_url || product.image_urls?.[0]
                ? <img src={product.image_url || product.image_urls[0]} alt="" loading="lazy" />
                : <span className="studio-product-fallback"><Icon name="bag" size={18} /></span>}
              <span className="studio-product-copy"><strong>{product.title}</strong><small>{product.category || 'Uncategorised'} · {money(product.price)}</small></span>
            </label>
          );
        })}
      </div>
      {!visible.length && <p className="muted">No product matches that search.</p>}
    </div>
  );
}

function SectionEditor({ section, index, total, onChange, onMove, onRemove, onUpload, uploading }) {
  return (
    <article className="studio-section">
      <div className="studio-section-head">
        <span className="studio-section-index">{index + 1}</span>
        <select value={section.type} onChange={event => onChange({ type: event.target.value })} aria-label="Section type">
          {sectionTypes.map(type => <option value={type.value} key={type.value}>{type.label}</option>)}
        </select>
        <div className="studio-section-move">
          <button type="button" className="text-button" disabled={index === 0} onClick={() => onMove(-1)} aria-label="Move section up">↑</button>
          <button type="button" className="text-button" disabled={index === total - 1} onClick={() => onMove(1)} aria-label="Move section down">↓</button>
          <button type="button" className="text-button studio-danger" onClick={onRemove} aria-label="Remove section">Remove</button>
        </div>
      </div>
      <label>Heading<input value={section.title} maxLength={120} onChange={event => onChange({ title: event.target.value })} placeholder={sectionLabel(section.type)} /></label>
      {['hero', 'banner', 'about', 'contact', 'featured', 'collections', 'categories', 'products'].includes(section.type) && (
        <label>Text<textarea rows={2} maxLength={600} value={section.body} onChange={event => onChange({ body: event.target.value })} placeholder={section.type === 'banner' ? 'Describe the promotion in one short sentence.' : 'Optional supporting words.'} /></label>
      )}
      {['hero', 'banner'].includes(section.type) && (
        <div className="studio-image-row">
          {section.image_url && <img src={section.image_url} alt="" loading="lazy" />}
          <label className="secondary-button studio-upload">{uploading ? 'Uploading…' : section.image_url ? 'Change image' : 'Add an image'}<input type="file" accept="image/jpeg,image/png,image/webp" hidden disabled={uploading} onChange={event => { const file = event.target.files?.[0]; event.target.value = ''; if (file) onUpload(file); }} /></label>
          {section.image_url && <button type="button" className="text-button" onClick={() => onChange({ image_url: '' })}>Remove image</button>}
        </div>
      )}
    </article>
  );
}

export default function StorefrontStudio({ user, onLogin, onNavigate }) {
  const [capability, setCapability] = useState({ loading: true, ready: false, missing: false });
  const [businesses, setBusinesses] = useState([]);
  const [orgId, setOrgId] = useState('');
  const [draft, setDraft] = useState(null);
  const [products, setProducts] = useState([]);
  const [collections, setCollections] = useState([]);
  const [analytics, setAnalytics] = useState(emptyAnalytics);
  const [collectionDraft, setCollectionDraft] = useState(null);
  const [loading, setLoading] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [uploading, setUploading] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [preview, setPreview] = useState(false);
  const [refresh, setRefresh] = useState(0);

  useEffect(() => {
    if (!user) { setCapability({ loading: false, ready: false, missing: false }); setLoaded(true); return; }
    let active = true;
    supabase.rpc('stage3_capabilities').then(({ data, error: failure }) => {
      if (!active) return;
      if (failure) { setCapability({ loading: false, ready: false, missing: ['PGRST202', '42883'].includes(failure.code) }); return; }
      setCapability({ loading: false, ready: data?.storefront_designer === true, missing: data?.storefront_designer !== true });
    }).catch(() => { if (active) setCapability({ loading: false, ready: false, missing: false }); });
    return () => { active = false; };
  }, [user?.id]);

  useEffect(() => {
    if (!user?.id || !capability.ready) { setLoaded(true); return; }
    let active = true;
    setLoading(true);
    Promise.all([
      supabase.from('business_organisations')
        .select('id,owner_id,kind,name,description,location,status,verification_state,phone,whatsapp,public_email,show_phone,show_whatsapp,show_public_email,logo_path')
        .eq('owner_id', user.id).order('created_at', { ascending: false }).limit(30),
      supabase.from('listings')
        .select('id,user_id,title,price,category,location,image_url,image_urls,status,deleted_at')
        .eq('user_id', user.id).order('created_at', { ascending: false }).limit(96),
    ]).then(([orgResult, productResult]) => {
      if (!active) return;
      if (orgResult.error) throw orgResult.error;
      setBusinesses(orgResult.data ?? []);
      setProducts((productResult.data ?? []).filter(product => !product.deleted_at && String(product.status || 'active') === 'active'));
      const first = orgResult.data?.[0];
      if (first && !orgId) setOrgId(first.id);
    }).catch(() => { if (active) setError('Your businesses could not be loaded right now.'); })
      .finally(() => { if (active) { setLoading(false); setLoaded(true); } });
    return () => { active = false; };
  }, [user?.id, capability.ready, orgId, refresh]);

  useEffect(() => {
    if (!orgId || !capability.ready) { setDraft(null); setCollections([]); setAnalytics(emptyAnalytics); return; }
    let active = true;
    setLoading(true); setError(''); setCollectionDraft(null);
    supabase.from('business_storefronts').select('*').eq('organisation_id', orgId).maybeSingle()
      .then(async ({ data, error: failure }) => {
        if (!active) return;
        if (failure) throw failure;
        const business = businesses.find(row => row.id === orgId);
        setDraft(data ? draftFromRow(data) : newStorefrontDraft(business));
        if (!data) { setCollections([]); setAnalytics(emptyAnalytics); return; }
        const [collectionResult, analyticsResult] = await Promise.all([
          supabase.from('storefront_collections').select('*').eq('storefront_id', data.id).order('sort_order', { ascending: true }),
          supabase.rpc('storefront_analytics', { p_storefront: data.id }),
        ]);
        if (!active) return;
        if (collectionResult.error) throw collectionResult.error;
        setCollections(collectionResult.data ?? []);
        setAnalytics(analyticsResult.data && !analyticsResult.error ? { ...emptyAnalytics, ...analyticsResult.data } : emptyAnalytics);
      }).catch(() => { if (active) setError('This storefront could not be loaded right now.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [orgId, capability.ready, businesses, refresh]);

  const business = useMemo(() => businesses.find(row => row.id === orgId) || null, [businesses, orgId]);
  const editable = capability.ready && !!draft;

  function patch(changes) { setDraft(current => ({ ...current, ...changes })); setNotice(''); }

  async function save(statusOverride) {
    if (!draft || busy) return;
    const nextStatus = statusOverride || draft.status;
    setBusy(true); setError(''); setNotice('');
    try {
      const payload = cleanStorefrontPayload({ ...draft, status: nextStatus });
      const { data, error: failure } = await supabase.rpc('save_business_storefront', { p_payload: payload });
      if (failure) throw failure;
      setDraft(draftFromRow(data));
      setNotice(nextStatus === 'published' ? 'Published. Your storefront link now works for customers.' : 'Saved. Your storefront stays private until you publish it.');
      setRefresh(value => value + 1);
    } catch (failure) {
      setError(failure?.message || 'The storefront could not be saved. Refresh before retrying.');
    } finally {
      setBusy(false);
    }
  }

  async function unpublish() {
    if (!draft?.id) return;
    if (!window.confirm('Unpublish this storefront? The address keeps working only after you publish again.')) return;
    setBusy(true); setError('');
    const { data, error: failure } = await supabase.rpc('set_storefront_status', { p_storefront: draft.id, p_published: false });
    if (failure) setError(failure.message || 'The storefront could not be unpublished.');
    else { setDraft(draftFromRow(data)); setNotice('Unpublished. Customers can no longer open the storefront.'); setRefresh(value => value + 1); }
    setBusy(false);
  }

  async function addImage(file, field) {
    if (!file) return;
    setUploading(field); setError('');
    try {
      const url = await uploadPublicImage(user, file, field === 'cover_url' ? 'covers' : field === 'logo_url' ? 'logos' : 'sections');
      if (field.startsWith('section-')) {
        const id = field.slice('section-'.length);
        setDraft(current => current ? {
          ...current,
          sections: (current.sections || []).map(section => section.id === id ? { ...section, image_url: url } : section),
        } : current);
        setNotice('');
      } else {
        patch({ [field]: url });
      }
    } catch (failure) {
      setError(failure.message);
    } finally {
      setUploading('');
    }
  }

  function toggleFeatured(id) {
    const key = String(id);
    const current = draft.featured_listing_ids || [];
    if (current.includes(key)) patch({ featured_listing_ids: current.filter(item => item !== key) });
    else if (current.length >= 24) setError('Feature up to 24 products.');
    else patch({ featured_listing_ids: [...current, key] });
  }

  function addSection() {
    patch({ sections: [...(draft.sections || []), makeSection('about')] });
  }

  function updateSection(index, changes) {
    patch({ sections: (draft.sections || []).map((section, position) => position === index ? { ...section, ...changes } : section) });
  }

  function moveSection(index, direction) {
    const next = [...(draft.sections || [])];
    const target = index + direction;
    if (target < 0 || target >= next.length) return;
    [next[index], next[target]] = [next[target], next[index]];
    patch({ sections: next });
  }

  function removeSection(index) {
    patch({ sections: (draft.sections || []).filter((_, position) => position !== index) });
  }

  function applyTemplateSections() {
    if (!window.confirm('Replace the current section order with the suggested layout for this template?')) return;
    patch({ sections: defaultSections(draft.template) });
  }

  function startCollection(collection = null) {
    setCollectionDraft(collection
      ? { id: collection.id, title: collection.title, description: collection.description || '', listing_ids: [...(collection.listing_ids || [])], sort_order: collection.sort_order || 0 }
      : { id: null, title: '', description: '', listing_ids: [], sort_order: collections.length });
  }

  function toggleCollectionProduct(id) {
    const key = String(id);
    setCollectionDraft(current => {
      if (!current) return current;
      if (current.listing_ids.includes(key)) return { ...current, listing_ids: current.listing_ids.filter(item => item !== key) };
      if (current.listing_ids.length >= 48) return current;
      return { ...current, listing_ids: [...current.listing_ids, key] };
    });
  }

  async function saveCollection(event) {
    event.preventDefault();
    if (!draft?.id || !collectionDraft || busy) return;
    setBusy(true); setError(''); setNotice('');
    try {
      const { error: failure } = await supabase.rpc('save_storefront_collection', {
        p_payload: {
          id: collectionDraft.id,
          storefront_id: draft.id,
          title: collectionDraft.title,
          description: collectionDraft.description,
          listing_ids: collectionDraft.listing_ids,
          sort_order: collectionDraft.sort_order,
        },
      });
      if (failure) throw failure;
      setCollectionDraft(null);
      setNotice('Collection saved. It appears wherever your layout shows collections.');
      setRefresh(value => value + 1);
    } catch (failure) {
      setError(failure?.message || 'The collection could not be saved.');
    } finally {
      setBusy(false);
    }
  }

  async function deleteCollection(collection) {
    if (!window.confirm(`Delete the “${collection.title}” collection? Products stay in your shop.`)) return;
    setBusy(true); setError('');
    const { error: failure } = await supabase.rpc('delete_storefront_collection', { p_collection: collection.id });
    if (failure) setError(failure.message || 'The collection could not be deleted.');
    else { setNotice('Collection deleted. Products were not removed.'); setRefresh(value => value + 1); }
    setBusy(false);
  }

  async function copyLink() {
    if (!draft?.slug) return;
    const url = new URL(storefrontPath(draft.slug), window.location.origin).href;
    try {
      await navigator.clipboard.writeText(url);
      setNotice('Storefront link copied. Share it in WhatsApp, social media or anywhere your customers are.');
    } catch {
      setNotice(`Share this link: ${url}`);
    }
  }

  const previewStorefront = draft ? {
    ...draft,
    business_name: business?.name || '',
    business_kind: business?.kind,
    business_description: business?.description || '',
    business_location: business?.location || '',
    business_phone: business?.show_phone ? business?.phone : '',
    business_whatsapp: business?.show_whatsapp ? business?.whatsapp : '',
    business_email: business?.show_public_email ? business?.public_email : '',
  } : null;

  if (!user) {
    return (
      <section className="platform-page storefront-studio">
        <header className="vertical-hero">
          <span className="eyebrow">ZAMNEXUS STOREFRONTS</span>
          <h1>Give your business its own shop.</h1>
          <p>Sign in to build a branded storefront, arrange your products into collections and share one link with customers.</p>
          <button className="primary-button" onClick={() => onLogin?.({ action: 'business', label: 'build your storefront' })}>Sign in to continue</button>
        </header>
      </section>
    );
  }

  if (capability.loading) return <section className="platform-page"><p role="status">Checking the storefront designer…</p></section>;

  if (!capability.ready) {
    return (
      <section className="platform-page storefront-studio">
        <header className="vertical-hero">
          <span className="eyebrow">ZAMNEXUS STOREFRONTS</span>
          <h1>Your business storefront.</h1>
          <p>A branded shop for your business, with its own address and your own product arrangement.</p>
        </header>
        <div className="setup-notice">
          <strong>The storefront designer is not open yet</strong>
          <p>It becomes available after the storefront update is enabled on this deployment. Your business profile and products are not affected.</p>
          <button className="text-button" onClick={() => onNavigate?.('Business')}>Open your business workspace</button>
        </div>
      </section>
    );
  }

  if (loaded && !businesses.length) {
    return (
      <section className="platform-page storefront-studio">
        <header className="vertical-hero">
          <span className="eyebrow">ZAMNEXUS STOREFRONTS</span>
          <h1>Your business storefront.</h1>
          <p>Every business you own can have its own branded shop inside ZamNexus.</p>
        </header>
        <div className="empty-state">
          <Icon name="store" size={44} />
          <h2>You do not have a business yet</h2>
          <p>Create a shop or workplace first. Once it is approved you can publish a storefront at your own address.</p>
          <button className="primary-button" onClick={() => onNavigate?.('Business')}>Open or create a business</button>
        </div>
      </section>
    );
  }

  if (preview && previewStorefront) {
    return (
      <section className="platform-page storefront-page">
        <div className="studio-preview-note" role="status"><strong>Preview</strong><span>Customers see this after you publish. Nothing is live yet.</span><button className="text-button" onClick={() => setPreview(false)}>Back to the editor</button></div>
        <StorefrontView
          storefront={previewStorefront}
          products={products}
          collections={collections}
          onOpenProduct={() => {}}
          onContact={() => setNotice('In the live storefront this opens a conversation with your business.')}
          onBack={() => setPreview(false)}
          preview
        />
      </section>
    );
  }

  const template = templateFor(draft?.template);
  const categories = storefrontCategories(products);
  const record = draft?.status === 'published';

  return (
    <section className="platform-page storefront-studio">
      <header className="vertical-hero storefront-studio-hero">
        <span className="eyebrow">ZAMNEXUS STOREFRONTS</span>
        <h1>Your business storefront.</h1>
        <p>A branded shop for your business with its own address, your products and a layout that fits how you sell.</p>
        <div className="listing-actions">
          <button className="secondary-button" onClick={() => setPreview(true)} disabled={!draft}>Preview storefront</button>
          {draft?.slug && <button className="text-button" onClick={copyLink}>Copy public link</button>}
          {record && <button className="text-button" onClick={() => onNavigate?.('Shops')}>Open the public directory</button>}
        </div>
      </header>

      {error && <p role="alert">{error}</p>}
      {notice && <p role="status" className="studio-notice">{notice}</p>}
      {loading && <p role="status">Loading your storefront…</p>}

      {loaded && businesses.length > 0 && (
        <div className="studio-business-bar">
          <label>Business<select value={orgId} onChange={event => setOrgId(event.target.value)}>{businesses.map(row => <option value={row.id} key={row.id}>{row.name}</option>)}</select></label>
          {business && (
            <div className="studio-business-state">
              <span className={`stay-status stay-status-${business.status === 'published' ? 'published' : 'draft'}`}>{business.status === 'published' ? 'Business published' : 'Business awaiting approval'}</span>
              <span className={`stay-status stay-status-${business.verification_state === 'verified' ? 'published' : 'draft'}`}>{business.verification_state === 'verified' ? 'Verified' : 'Not verified'}</span>
              <span className={`stay-status stay-status-${record ? 'published' : 'draft'}`}>{record ? 'Storefront live' : 'Storefront private'}</span>
            </div>
          )}
        </div>
      )}

      {editable && (
        <>
          <section className="studio-card">
            <div className="studio-card-head"><div><span className="eyebrow">1 · IDENTITY</span><h2>How customers recognise you</h2></div><span className="muted">{template.summary}</span></div>
            <div className="studio-image-uploads">
              <div className="studio-logo-upload">
                {draft.logo_url ? <img src={draft.logo_url} alt="Business logo preview" /> : <span className="studio-logo-fallback">{(business?.name || 'ZN').slice(0, 2).toUpperCase()}</span>}
                <label className="secondary-button">{uploading === 'logo_url' ? 'Uploading…' : 'Upload logo'}<input type="file" accept="image/jpeg,image/png,image/webp" hidden disabled={!!uploading} onChange={event => { const file = event.target.files?.[0]; event.target.value = ''; addImage(file, 'logo_url'); }} /></label>
                {draft.logo_url && <button type="button" className="text-button" onClick={() => patch({ logo_url: '' })}>Remove</button>}
              </div>
              <div className="studio-cover-upload">
                {draft.cover_url ? <img src={draft.cover_url} alt="Storefront cover preview" /> : <span className="studio-cover-placeholder"><Icon name="store" size={26} /><small>Add a cover photo</small></span>}
                <label className="secondary-button">{uploading === 'cover_url' ? 'Uploading…' : draft.cover_url ? 'Change cover' : 'Upload cover'}<input type="file" accept="image/jpeg,image/png,image/webp" hidden disabled={!!uploading} onChange={event => { const file = event.target.files?.[0]; event.target.value = ''; addImage(file, 'cover_url'); }} /></label>
                {draft.cover_url && <button type="button" className="text-button" onClick={() => patch({ cover_url: '' })}>Remove</button>}
              </div>
            </div>
            <div className="form-columns">
              <label>Storefront address<input value={draft.slug} disabled={!!draft.id} maxLength={80} onChange={event => patch({ slug: event.target.value.toLowerCase().replace(/[^a-z0-9-]/g, '-') })} placeholder="e.g. kapalu-home" /><small>{draft.id ? `Your link: ${storefrontPath(draft.slug)}` : 'Letters, numbers and dashes. It is fixed after the first save.'}</small></label>
              <label>Tagline<input value={draft.tagline} maxLength={160} onChange={event => patch({ tagline: event.target.value })} placeholder="One line customers remember" /></label>
            </div>
            <label>About the business<textarea rows={4} maxLength={3000} value={draft.about} onChange={event => patch({ about: event.target.value })} placeholder="What you sell, where you are and what makes your business different." /></label>
          </section>

          <section className="studio-card">
            <div className="studio-card-head"><div><span className="eyebrow">2 · DESIGN</span><h2>Template and colours</h2></div><button type="button" className="text-button" onClick={applyTemplateSections}>Use this template’s suggested sections</button></div>
            <div className="studio-template-grid">
              {storefrontTemplates.map(item => (
                <button type="button" key={item.value} className={`studio-template${draft.template === item.value ? ' is-selected' : ''}`} onClick={() => patch({ template: item.value })} aria-pressed={draft.template === item.value}>
                  <strong>{item.label}</strong><small>{item.summary}</small>
                </button>
              ))}
            </div>
            <div className="studio-theme-grid">
              {storefrontThemes.map(item => {
                const colors = item.colors;
                return (
                  <button type="button" key={item.value} className={`studio-theme${draft.theme === item.value ? ' is-selected' : ''}`} onClick={() => patch({ theme: item.value })} aria-pressed={draft.theme === item.value}>
                    <span className="studio-swatches" style={{ background: colors.bg }}>
                      <i style={{ background: colors.ink }} /><i style={{ background: colors.accent }} /><i style={{ background: colors.soft }} />
                    </span>
                    <span>{item.label}</span>
                  </button>
                );
              })}
            </div>
            <p className="muted">Only approved colour combinations are available, so every storefront stays readable and consistent with ZamNexus.</p>
          </section>

          <section className="studio-card">
            <div className="studio-card-head">
              <div><span className="eyebrow">3 · LAYOUT</span><h2>Sections, in the order customers see them</h2></div>
              <button type="button" className="secondary-button" onClick={addSection}>Add a section</button>
            </div>
            <p className="muted">{draft.sections.length} of 12 sections. Use the arrows to change the order. The welcome banner always opens the page.</p>
            <div className="studio-sections">
              {draft.sections.map((section, index) => (
                <SectionEditor
                  key={section.id}
                  section={section}
                  index={index}
                  total={draft.sections.length}
                  uploading={uploading === `section-${section.id}`}
                  onChange={changes => updateSection(index, changes)}
                  onMove={direction => moveSection(index, direction)}
                  onRemove={() => removeSection(index)}
                  onUpload={file => addImage(file, `section-${section.id}`)}
                />
              ))}
              {!draft.sections.length && <p className="muted">No sections yet. Add a welcome banner, featured products or an about section.</p>}
            </div>
          </section>

          <section className="studio-card">
            <div className="studio-card-head"><div><span className="eyebrow">4 · FEATURED</span><h2>Products to lead with</h2></div><span className="muted">{draft.featured_listing_ids.length} featured</span></div>
            <ProductPicker products={products} selected={draft.featured_listing_ids} onToggle={toggleFeatured} limit={24} />
          </section>

          <section className="studio-card">
            <div className="studio-card-head">
              <div><span className="eyebrow">5 · COLLECTIONS</span><h2>Group products the way you sell them</h2></div>
              {draft.id && <button type="button" className="secondary-button" onClick={() => startCollection()}>New collection</button>}
            </div>
            {!draft.id && <p className="muted">Save the storefront once, then collections become available.</p>}
            {draft.id && (
              <>
                <div className="studio-collection-list">
                  {collections.map(collection => (
                    <article className="studio-collection" key={collection.id}>
                      <div><strong>{collection.title}</strong><small>{collection.listing_ids?.length || 0} {collection.listing_ids?.length === 1 ? 'product' : 'products'} · /{collection.slug}</small>{collection.description && <p>{collection.description}</p>}</div>
                      <div className="studio-collection-actions"><button type="button" className="text-button" onClick={() => startCollection(collection)}>Edit</button><button type="button" className="text-button studio-danger" onClick={() => deleteCollection(collection)}>Delete</button></div>
                    </article>
                  ))}
                  {!collections.length && <p className="muted">No collections yet. “New arrivals”, “Living room” or “Phones under K5,000” are good starting points.</p>}
                </div>
                {collectionDraft && (
                  <form className="module-form studio-collection-form" onSubmit={saveCollection}>
                    <div className="studio-card-head"><h3>{collectionDraft.id ? 'Edit collection' : 'New collection'}</h3><button type="button" className="text-button" onClick={() => setCollectionDraft(null)}>Cancel</button></div>
                    <label>Collection name<input value={collectionDraft.title} required minLength={2} maxLength={120} onChange={event => setCollectionDraft(current => ({ ...current, title: event.target.value }))} placeholder="e.g. New arrivals" /></label>
                    <label>Description<textarea rows={2} maxLength={600} value={collectionDraft.description} onChange={event => setCollectionDraft(current => ({ ...current, description: event.target.value }))} /></label>
                    <ProductPicker products={products} selected={collectionDraft.listing_ids} onToggle={toggleCollectionProduct} limit={48} />
                    <button className="primary-button" disabled={busy}>{busy ? 'Saving…' : 'Save collection'}</button>
                  </form>
                )}
              </>
            )}
          </section>

          <section className="studio-card studio-publish">
            <div className="studio-card-head"><div><span className="eyebrow">6 · PUBLISH</span><h2>{record ? 'Your storefront is live' : 'Publish when you are ready'}</h2></div></div>
            <p className="muted">{business?.status !== 'published' || business?.verification_state !== 'verified' ? 'Your business must be approved and verified before the storefront can go live. You can still save and preview it.' : 'Your business is approved. Publishing makes the storefront and its address visible to customers.'}</p>
            {draft.slug && <p className="studio-link-line">Public link: <strong>{storefrontPath(draft.slug)}</strong>{record && <button type="button" className="text-button" onClick={copyLink}>Copy</button>}</p>}
            <div className="listing-actions">
              <button type="button" className="secondary-button" onClick={() => save()} disabled={busy}>{busy ? 'Saving…' : 'Save draft'}</button>
              {record
                ? <button type="button" className="text-button studio-danger" onClick={unpublish} disabled={busy}>Unpublish storefront</button>
                : <button type="button" className="primary-button" onClick={() => save('published')} disabled={busy}>Publish storefront</button>}
              <button type="button" className="text-button" onClick={() => setPreview(true)}>Preview first</button>
            </div>
          </section>

          {draft.id && (
            <section className="studio-card studio-analytics">
              <div className="studio-card-head"><div><span className="eyebrow">LAST 30 DAYS</span><h2>Storefront activity</h2></div></div>
              <div className="studio-metrics">
                <span><strong>{analytics.views_30d}</strong><small>Storefront views</small></span>
                <span><strong>{analytics.product_clicks_30d}</strong><small>Product opens</small></span>
                <span><strong>{analytics.contacts_30d}</strong><small>Contact clicks</small></span>
                <span><strong>{analytics.products}</strong><small>Products in your shop</small></span>
              </div>
              <p className="muted">Counts are private to you. Visits are counted once per customer in a 30-minute window.</p>
            </section>
          )}

          <section className="studio-card studio-guide">
            <h2>What customers see</h2>
            <p><strong>{business?.name}</strong> in {template.label.toLowerCase()} layout with {categories.length || 'your'} categories, {draft.featured_listing_ids.length} featured product{draft.featured_listing_ids.length === 1 ? '' : 's'} and {collections.length} collection{collections.length === 1 ? '' : 's'}. Customers can save products, message the business and check out through ZamNexus.</p>
          </section>
        </>
      )}
    </section>
  );
}

import { Icon } from './Design';
import ProductCard from './ProductCard';
import { money, listingPhotos } from '../lib/listings';
import { shoppingCategoryLabel } from '../lib/marketplaceCategories';
import {
  cleanSections, sectionLabel, themeStyle, templateFor, storefrontCategories,
} from '../lib/storefronts';

function ProductGrid({ products, onOpenProduct, savedIds, onToggleSave, savingLike, empty }) {
  if (!products.length) return <p className="muted">{empty || 'No products have been added to this section yet.'}</p>;
  return (
    <div className="storefront-product-grid">
      {products.map(product => (
        <ProductCard
          key={product.id}
          product={product}
          onOpen={onOpenProduct}
          formatMoney={money}
          saved={!!savedIds?.has?.(String(product.id))}
          saving={savingLike === product.id}
          onToggleSave={onToggleSave}
        />
      ))}
    </div>
  );
}

export default function StorefrontView({
  storefront, products = [], collections = [], onOpenProduct, onContact, onBack,
  preview = false, savedIds, onToggleSave, savingLike,
}) {
  const byId = new Map(products.map(product => [String(product.id), product]));
  const featured = (storefront?.featured_listing_ids || []).map(id => byId.get(String(id))).filter(Boolean);
  const categories = storefrontCategories(products);
  const sections = cleanSections(storefront?.sections);
  const name = storefront?.business_name || storefront?.name || 'Your business';
  const initials = name.split(/\s+/).slice(0, 2).map(part => part[0]).join('').toUpperCase();
  const template = templateFor(storefront?.template);
  const coverPhotos = [...featured, ...products]
    .flatMap(product => listingPhotos(product).slice(0, 1))
    .filter((src, index, all) => all.indexOf(src) === index)
    .slice(0, 4);

  function openProduct(product) {
    onOpenProduct?.(product);
  }

  function renderSection(section) {
    if (section.type === 'featured') {
      return (
        <section className="storefront-section" key={section.id}>
          <div className="storefront-section-head"><h2>{section.title || 'Featured products'}</h2></div>
          <ProductGrid products={featured} onOpenProduct={openProduct} savedIds={savedIds} onToggleSave={onToggleSave} savingLike={savingLike} empty={preview ? 'Choose featured products below to fill this section.' : 'The business has not featured products yet.'} />
        </section>
      );
    }
    if (section.type === 'collections') {
      return (
        <section className="storefront-section" key={section.id}>
          <div className="storefront-section-head"><h2>{section.title || 'Shop by collection'}</h2>{section.body && <p>{section.body}</p>}</div>
          {collections.length ? collections.map(collection => {
            const items = (collection.listing_ids || []).map(id => byId.get(String(id))).filter(Boolean);
            return (
              <article className="storefront-collection" key={collection.id}>
                <div className="storefront-collection-head"><h3>{collection.title}</h3>{collection.description && <p>{collection.description}</p>}</div>
                <ProductGrid products={items} onOpenProduct={openProduct} savedIds={savedIds} onToggleSave={onToggleSave} savingLike={savingLike} empty="This collection has no products yet." />
              </article>
            );
          }) : <p className="muted">{preview ? 'Create a collection below to group products here.' : 'No collections have been published yet.'}</p>}
        </section>
      );
    }
    if (section.type === 'categories') {
      return (
        <section className="storefront-section" key={section.id}>
          <div className="storefront-section-head"><h2>{section.title || 'Shop by category'}</h2></div>
          {categories.length ? (
            <div className="storefront-category-grid">
              {categories.map(category => {
                const count = products.filter(product => shoppingCategoryLabel(product.category) === category).length;
                return <span className="storefront-category" key={category}><strong>{category}</strong><small>{count} {count === 1 ? 'item' : 'items'}</small></span>;
              })}
            </div>
          ) : <p className="muted">Categories appear as the business adds products.</p>}
        </section>
      );
    }
    if (section.type === 'banner') {
      return (
        <section className="storefront-section storefront-banner" key={section.id}>
          {section.image_url && <img src={section.image_url} alt="" loading="lazy" />}
          <div><h2>{section.title || 'A special offer'}</h2>{section.body && <p>{section.body}</p>}</div>
        </section>
      );
    }
    if (section.type === 'about') {
      const text = section.body || storefront?.about || storefront?.business_description || '';
      return (
        <section className="storefront-section" key={section.id}>
          <div className="storefront-section-head"><h2>{section.title || 'About us'}</h2></div>
          <p className="storefront-about">{text || (preview ? 'Tell customers what your business does and what makes it different.' : 'This business has not added an about section yet.')}</p>
        </section>
      );
    }
    if (section.type === 'contact') {
      return (
        <section className="storefront-section storefront-contact" key={section.id}>
          <div>
            <h2>{section.title || 'Visit or contact us'}</h2>
            {section.body && <p>{section.body}</p>}
            {storefront?.business_location && <p className="storefront-contact-line"><Icon name="pin" size={15} /> {storefront.business_location}</p>}
            {storefront?.business_phone && <p className="storefront-contact-line"><Icon name="phone" size={15} /> {storefront.business_phone}</p>}
            {storefront?.business_email && <p className="storefront-contact-line"><Icon name="message" size={15} /> {storefront.business_email}</p>}
          </div>
          <button className="primary-button" onClick={onContact}>Message the business</button>
        </section>
      );
    }
    if (section.type === 'products') {
      return (
        <section className="storefront-section" key={section.id}>
          <div className="storefront-section-head"><h2>{section.title || 'Everything in store'}</h2></div>
          <ProductGrid products={products} onOpenProduct={openProduct} savedIds={savedIds} onToggleSave={onToggleSave} savingLike={savingLike} />
        </section>
      );
    }
    return (
      <section className="storefront-section storefront-intro" key={section.id}>
        <h2>{section.title || 'Welcome'}</h2>
        {section.body && <p>{section.body}</p>}
        {!section.body && preview && <p className="muted">Add a short welcome message for customers.</p>}
      </section>
    );
  }

  const ordered = sections.filter(section => section.type !== 'hero');
  const heroSection = sections.find(section => section.type === 'hero');

  return (
    <div className={`storefront-view${preview ? ' is-preview' : ''}`} style={themeStyle(storefront?.theme)}>
      <div className="storefront-topbar">
        <button type="button" className="storefront-back" onClick={onBack}>← Back to {preview ? 'the editor' : 'shops'}</button>
        <span className="storefront-powered">A ZamNexus business storefront</span>
      </div>

      <header className="storefront-hero">
        <div className={`storefront-cover${!storefront?.cover_url&&coverPhotos.length?' has-collage':''}`} style={storefront?.cover_url ? { backgroundImage: `url(${storefront.cover_url})` } : undefined}>
          {!storefront?.cover_url && coverPhotos.length ? (
            <div className="storefront-cover-collage" aria-hidden="true">
              {coverPhotos.map(src => <span key={src} style={{ backgroundImage: `url(${src})` }} />)}
            </div>
          ) : null}
          {!storefront?.cover_url && !coverPhotos.length && <span className="storefront-cover-fallback">{template.label}</span>}
          {!storefront?.cover_url && !coverPhotos.length && (
            <div className="storefront-cover-art" aria-hidden="true">
              <span><Icon name="bag" size={30} /></span>
              <span><Icon name="home" size={30} /></span>
              <span><Icon name="food" size={30} /></span>
              <span><Icon name="car" size={30} /></span>
            </div>
          )}
        </div>
        <div className="storefront-identity">
          {storefront?.logo_url
            ? <img className="storefront-logo" src={storefront.logo_url} alt={`${name} logo`} />
            : <span className="storefront-logo storefront-logo-fallback">{initials || 'ZN'}</span>}
          <div>
            <span className="eyebrow">{template.label} store</span>
            <h1>{name}</h1>
            {storefront?.tagline && <p>{storefront.tagline}</p>}
            {!storefront?.tagline && preview && <p className="muted">Add a one-line tagline to introduce your business.</p>}
          </div>
        </div>
        {heroSection && (heroSection.title || heroSection.body) && (
          <div className="storefront-hero-note">
            {heroSection.title && <strong>{heroSection.title}</strong>}
            {heroSection.body && <p>{heroSection.body}</p>}
          </div>
        )}
      </header>

      <main className="storefront-body">
        {ordered.length ? ordered.map(renderSection) : (
          <section className="storefront-section">
            <h2>{name}</h2>
            <p className="muted">{preview ? `Start with the suggested ${sectionLabel('featured').toLowerCase()} and collections for the ${template.label.toLowerCase()} template.` : 'This storefront is being prepared.'}</p>
            <ProductGrid products={featured.length ? featured : products.slice(0, 8)} onOpenProduct={openProduct} savedIds={savedIds} onToggleSave={onToggleSave} savingLike={savingLike} />
          </section>
        )}
      </main>

      <footer className="storefront-footer">
        <div><strong>{name}</strong>{storefront?.business_location && <span>{storefront.business_location}</span>}</div>
        <div className="storefront-footer-actions">
          <button className="secondary-button" onClick={onContact}>Contact the business</button>
          <button className="text-button" onClick={onBack}>Return to the main marketplace</button>
        </div>
      </footer>
    </div>
  );
}

import { shoppingListings, shoppingCategoryLabel } from '../lib/marketplaceCategories';
import CommunityImage from './CommunityImage';
import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { Icon } from './Design';
import { sortFeedListings } from '../lib/availability';
import { filterProducts } from '../lib/discovery';
import ProductCard from './ProductCard';
import { isBusinessVerified } from '../lib/businessVerification';

export default function SellerProfile({
  seller,
  ready,
  now,
  onProduct,
  onMessage,
  onBack,
  signedIn = true,
  user,
  onCommunity,
  onReport
}) {
  const [shop, setShop] = useState(null);
  const [business, setBusiness] = useState(null);
  const [community, setCommunity] = useState([]);
  const [publicProfile, setPublicProfile] = useState(null);
  const [verifiedBusiness, setVerifiedBusiness] = useState(false);
  const [items, setItems] = useState([]);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);
  const [refresh, setRefresh] = useState(0);
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState('All Items');
  const [sort, setSort] = useState('recommended');
  const [limit, setLimit] = useState(12);
  const [soldLimit, setSoldLimit] = useState(8);

  const currentTime = now instanceof Date ? now.getTime() : Date.now();

  const allItems = shoppingListings(items);

  // Sold listings are kept separately from products currently for sale.
  const soldItems = allItems
    .filter(item => item.status === 'sold' && item.sold_at)
    .sort((a, b) => Date.parse(b.sold_at) - Date.parse(a.sold_at));

  // Sold products never appear in the available-product catalogue.
  const availableItems = allItems.filter(item => item.status !== 'sold');

  const catalogue = sortFeedListings(
    filterProducts(availableItems, { search, category: 'All Items' })
      .filter(item => category === 'All Items' || shoppingCategoryLabel(item.category) === category),
    sort,
    now
  );

  const filteredSoldItems = filterProducts(soldItems, {
    search,
    category: 'All Items'
  }).filter(item => category === 'All Items' || shoppingCategoryLabel(item.category) === category);

  const money = value =>
    value == null
      ? 'Price on enquiry'
      : new Intl.NumberFormat('en-ZM', {
          style: 'currency',
          currency: 'ZMW',
          currencyDisplay: 'code',
          maximumFractionDigits: 2
        }).format(Number(value));

  function soldDate(value) {
    if (!value) return 'Sale date unavailable';

    const timestamp = Date.parse(value);
    if (!Number.isFinite(timestamp)) return 'Sale date unavailable';

    return new Intl.DateTimeFormat('en-ZM', {
      timeZone: 'Africa/Lusaka',
      day: 'numeric',
      month: 'long',
      year: 'numeric'
    }).format(new Date(timestamp));
  }

  function isArchived(item) {
    const soldTime = Date.parse(item.sold_at || '');
    return Number.isFinite(soldTime) &&
      currentTime >= soldTime + 7 * 24 * 60 * 60 * 1000;
  }

  useEffect(() => {
    let active = true;

    setLoading(true);
    setError('');

    supabase
      .from('seller_shops')
      .select('*')
      .eq('owner_id', seller.id)
      .eq('status', 'published')
      .maybeSingle()
      .then(({ data, error: failure }) => {
        if (active && !failure) setShop(data);
      })
      .catch(() => {});

    // The public directory and the seller page are the same identity: prefer the
    // verified business record so a shop card never opens a different name.
    supabase
      .from('public_business_profiles')
      .select('name,description,location,logo_path,verification_state')
      .eq('owner_id', seller.id)
      .order('name', { ascending: true })
      .limit(1)
      .then(({ data, error: failure }) => {
        if (active && !failure) setBusiness(data?.[0] ?? null);
      })
      .catch(() => {});

    supabase
      .from('community_entries')
      .select('*')
      .eq('owner_id', seller.id)
      .eq('status', 'published')
      .order('created_at', { ascending: false })
      .limit(12)
      .then(({ data, error: failure }) => {
        if (active && !failure) setCommunity(data ?? []);
      })
      .catch(() => {});

    // Public seller details are consent-filtered and open to visitors (migration 042).
    supabase
      .rpc('public_seller_profile', { p_user_id: seller.id })
      .then(({ data, error: failure }) => {
        if (active && !failure) setPublicProfile(data);
      })
      .catch(() => {});

    // A verification badge is rendered only when the server confirms a genuine
    // approved decision. A failed or absent RPC never produces a badge.
    isBusinessVerified(seller.id).then(value => {
      if (active) setVerifiedBusiness(value);
    });

    const query = supabase
      .from(ready ? 'marketplace_listings' : 'listings')
      .select('*')
      .eq('user_id', seller.id);

    (ready ? query.is('deleted_at', null) : query)
      .then(({ data, error: failure }) => {
        if (!active) return;

        if (failure) {
          setError('Unable to load this seller. Please retry.');
        } else {
          setItems(shoppingListings(data ?? []));
          setError('');
        }
      })
      .catch(() => {
        if (active) {
          setError('Unable to load this seller. Please retry.');
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [seller.id, ready, refresh]);

  const sellerName =
    shop?.name ||
    business?.name ||
    publicProfile?.shop_name ||
    seller.name ||
    'Local seller';
  const sellerLocation =
    shop?.location || business?.location || publicProfile?.location || '';
  const sellerInitials =
    sellerName
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map(part => part[0])
      .join('')
      .toUpperCase() || 'S';
  const sellerCategories = [
    ...new Set(allItems.map(row => shoppingCategoryLabel(row.category)).filter(Boolean))
  ].sort();
  const showSoldHistory = !loading && filteredSoldItems.length > 0;

  return (
    <section className="form-page seller-page">
      <button className="back-button" onClick={onBack}>
        ← Back to listings
      </button>

      <header className="seller-head">
        <div className="seller-avatar">
          {publicProfile?.avatar_path ? (
            <img
              src={supabase.storage
                .from('avatars')
                .getPublicUrl(publicProfile.avatar_path).data.publicUrl}
              alt=""
            />
          ) : (
            <span aria-hidden="true">{sellerInitials}</span>
          )}
        </div>

        <div className="seller-head-info">
          <span className="eyebrow">MEET YOUR LOCAL SELLER</span>
          <h1>{sellerName}</h1>
          <div className="seller-meta">
            {verifiedBusiness && (
              <span className="verification-chip verified">
                <Icon name="shield" size={14} />
                <span>Verified business</span>
              </span>
            )}
            {publicProfile?.username && <span>@{publicProfile.username}</span>}
            {sellerLocation && (
              <span className="seller-place">
                <Icon name="pin" size={14} />
                {sellerLocation}
              </span>
            )}
          </div>
        </div>
      </header>

      {publicProfile?.whatsapp && (
        <a
          className="secondary-button seller-whatsapp"
          href={`https://wa.me/${publicProfile.whatsapp.replace('+', '')}`}
          target="_blank"
          rel="noopener noreferrer"
        >
          <Icon name="message" size={16} />
          WhatsApp seller
        </a>
      )}

      {shop?.media_paths?.[0] && (
        <CommunityImage
          className="storefront-banner"
          path={shop.media_paths[0]}
          alt={`${shop.name} storefront`}
        />
      )}

      {shop && (shop.description || shop.hours || shop.policies) && (
        <section className="shop-about">
          {shop.description && (
            <p className="preserve-lines">{shop.description}</p>
          )}

          {shop.hours && (
            <p className="preserve-lines">
              <strong>Business hours</strong>
              <br />
              {shop.hours}
            </p>
          )}

          {shop.policies && (
            <p className="preserve-lines">
              <strong>Shop policies</strong>
              <br />
              {shop.policies}
            </p>
          )}
        </section>
      )}

      {business && !shop && business.description && (
        <section className="shop-about">
          <p className="preserve-lines">{business.description}</p>
        </section>
      )}

      {error && (
        <p role="alert">
          {error}{' '}
          <button onClick={() => setRefresh(value => value + 1)}>
            Retry
          </button>
        </p>
      )}

      {allItems.length > 0 && (
        <div className="seller-tools">
          <label className="seller-search">
            <span className="sr-only">Search this seller</span>
            <Icon name="search" size={16} />
            <input
              placeholder="Search this seller"
              value={search}
              onChange={event => {
                setSearch(event.target.value);
                setLimit(12);
                setSoldLimit(8);
              }}
            />
          </label>

          {sellerCategories.length > 1 && (
            <label className="seller-select">
              <span className="sr-only">Category</span>
              <select
                value={category}
                onChange={event => {
                  setCategory(event.target.value);
                  setLimit(12);
                  setSoldLimit(8);
                }}
              >
                <option>All Items</option>
                {sellerCategories.map(value => (
                  <option key={value}>{value}</option>
                ))}
              </select>
            </label>
          )}

          <label className="seller-select">
            <span className="sr-only">Sort available products</span>
            <select value={sort} onChange={event => setSort(event.target.value)}>
              <option value="recommended">Recommended</option>
              <option value="low">Lowest price</option>
              <option value="high">Highest price</option>
              <option value="new">Newest</option>
            </select>
          </label>
        </div>
      )}

      <section className="seller-available-products">
        <h2>Available Products</h2>

        {loading ? (          <p role="status">Loading seller listings...</p>
        ) : !error && catalogue.length === 0 ? (
          <p className="seller-empty">No products for sale right now.</p>
        ) : (
          <>
            <p className="seller-count">{catalogue.length} available {catalogue.length === 1 ? 'product' : 'products'}</p>

            <div className="product-grid">
              {catalogue.slice(0, limit).map(item => (
                <div className="seller-product-cell" key={item.id}>
                  <ProductCard
                    product={item}
                    onOpen={onProduct}
                    formatMoney={money}
                  />
                  {onMessage && (
                    <button
                      className="text-button"
                      onClick={() => onMessage(item)}
                    >
                      Ask about this item
                    </button>
                  )}
                </div>
              ))}
            </div>

            {catalogue.length > limit && (
              <button
                className="secondary-button"
                onClick={() => setLimit(value => value + 12)}
              >
                Show more products
              </button>
            )}
          </>
        )}
      </section>

      {showSoldHistory && (
        <section className="seller-sold-history">
        <span className="eyebrow">SELLER'S SALES RECORD</span>
        <h2>Previously Sold</h2>

        <p className="muted">
          These products have already been sold. They remain in the seller's
          public history and are not available for purchase.
        </p>

        {loading ? (
          <p role="status">Loading sold history...</p>
        ) : filteredSoldItems.length === 0 ? (
          <p>No previous sales to display yet.</p>
        ) : (
          <>
            <p>{filteredSoldItems.length} previously sold products</p>

            <div className="product-grid">
              {filteredSoldItems.slice(0, soldLimit).map(item => (
                <article className="sold-history-item" key={item.id}>
                  <span className="availability-badge status-sold">
                    SOLD
                  </span>

                  <ProductCard
                    product={item}
                    onOpen={onProduct}
                    formatMoney={money}
                  />

                  <div className="sold-history-meta">
                    <p>
                      <strong>Sold:</strong> {soldDate(item.sold_at)}
                    </p>

                    <p>
                      {isArchived(item)
                        ? 'Archived from the normal marketplace after seven days.'
                        : 'Recently sold.'}
                    </p>
                  </div>
                </article>
              ))}
            </div>

            {filteredSoldItems.length > soldLimit && (
              <button
                className="secondary-button"
                onClick={() => setSoldLimit(value => value + 8)}
              >
                Show more sold items
              </button>
            )}
          </>
        )}
        </section>
      )}

      {community.length > 0 && onCommunity && (
        <section className="provider-portfolio">
          <h2>Services & community listings</h2>

          {community.map(item => (
            <article className="managed-listing" key={item.id}>
              <span className="eyebrow">{item.kind}</span>

              <h3>
                <button
                  className="listing-title"
                  onClick={() => onCommunity(item)}
                >
                  {item.title}
                </button>
              </h3>

              <p>
                {item.category} · {item.location}
              </p>

              {item.kind === 'service' && item.extra && (
                <p className="preserve-lines">{item.extra}</p>
              )}
            </article>
          ))}
        </section>
      )}

      {onReport && (
        <button className="text-button" onClick={onReport}>
          Prepare a user report
        </button>
      )}
    </section>
  );
}

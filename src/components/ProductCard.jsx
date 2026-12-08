import { Icon, ProductPlaceholder } from './Design';
import { listingPhotos, listingImageFit } from '../lib/listings';
import { useState } from 'react';

// Compact listing card: image, two-line name, price and one-line location.
// The favourite control sits on the photograph, not in the information area,
// so the details beneath stay short and every card keeps the same height.
export default function ProductCard({
  product,
  onOpen,
  formatMoney,
  saved = false,
  saving = false,
  onToggleSave,
}) {
  const photo = listingPhotos(product)[0];
  const [failedPhoto, setFailedPhoto] = useState(null);
  const showPhoto = photo && failedPhoto !== photo;
  const fit = listingImageFit(product);
  const fullLocation = product.location
    ? product.location.replace(/,\s*Zambia\s*$/i, '').trim()
    : '';
  const locationParts = fullLocation
    ? fullLocation.split(',').map(part => part.trim()).filter(Boolean)
    : [];
  // Phones lead with the district, then the wider area, and truncate after it.
  const mobileLocation = locationParts.length
    ? [locationParts[locationParts.length - 1], ...locationParts.slice(0, -1)].join(', ')
    : 'Location not provided';

  return (
    <article className="product-card">
      <div className="product-media">
        <button
          type="button"
          className={`product-art product-photo-button ${fit === 'cover' ? 'is-cover' : 'is-contain'}`}
          aria-label={`View ${product.title || 'product'}`}
          onClick={() => onOpen(product)}
        >
          {showPhoto ? (
            <img
              src={photo}
              alt=""
              loading="lazy"
              decoding="async"
              onError={() => setFailedPhoto(photo)}
            />
          ) : (
            <ProductPlaceholder category={product.category} />
          )}
        </button>
        {onToggleSave && (
          <button
            type="button"
            className="product-save"
            aria-pressed={saved}
            aria-label={saved ? 'Remove from saved' : 'Save product'}
            title={saved ? 'Remove from saved' : 'Save product'}
            disabled={saving}
            onClick={() => onToggleSave(product)}
          >
            <Icon name="heart" size={18} />
          </button>
        )}
      </div>
      <div className="product-info">
        <h3>
          <button type="button" className="listing-title" title={product.title} onClick={() => onOpen(product)}>
            {product.title || 'Untitled listing'}
          </button>
        </h3>
        <div className="product-meta">
          <strong className="product-price">{formatMoney(product.price)}</strong>
          <span className="product-location" title={fullLocation || 'Location not provided'}>
            <Icon name="pin" size={12} />
            <span className="loc-full">{fullLocation || 'Location not provided'}</span>
            <span className="loc-short">{mobileLocation}</span>
          </span>
        </div>
      </div>
    </article>
  );
}

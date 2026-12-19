import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { Icon } from './Design';
import { money } from '../lib/listings';
import { applySeo, routeMetadata, stayMetadata } from '../lib/seo';
import {
  accommodationTypeLabel, stayPriceLabel, stayPlace, stayAvailabilityLabel,
  pricePeriodLabel, unitTypeLabel, stayError,
} from '../lib/accommodation';

export default function PublicStay({ slug, user, onLogin, onNavigate, onConversation, onOpenStay }) {
  const [stay, setStay] = useState(null);
  const [units, setUnits] = useState([]);
  const [moreStays, setMoreStays] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [activePhoto, setActivePhoto] = useState(0);
  const [contactBusy, setContactBusy] = useState(false);
  const [contactError, setContactError] = useState('');

  useEffect(() => {
    let active = true;
    setLoading(true); setError(''); setStay(null); setUnits([]); setMoreStays([]); setActivePhoto(0);
    supabase.from('public_accommodation_listings').select('*').eq('slug', slug).maybeSingle()
      .then(async ({ data, error: failure }) => {
        if (!active) return;
        if (failure) throw failure;
        if (!data) { setError('This place is no longer available.'); return; }
        setStay(data);
        if (data.city) {
          supabase.from('public_accommodation_listings')
            .select('id, slug, title, city, area, province, photos, price, price_period, property_type')
            .eq('city', data.city).neq('id', data.id).limit(3)
            .then(({ data: rows }) => { if (active) setMoreStays(rows ?? []); });
        }
        if (data.has_units) {
          const { data: rows, error: unitsError } = await supabase.from('public_accommodation_units').select('*').eq('listing_id', data.id).order('sort_order', { ascending: true });
          if (!active) return;
          if (unitsError) throw unitsError;
          setUnits(rows ?? []);
        }
      }).catch(() => { if (active) setError('This place could not be loaded right now.'); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [slug]);

  useEffect(() => {
    if (stay) {
      applySeo(stayMetadata(stay, slug));
    } else if (!loading) {
      applySeo({ ...routeMetadata(window.location.pathname), robots: 'noindex,nofollow' });
    }
  }, [stay, loading, slug]);

  async function messageHost() {
    if (!stay) return;
    if (!user) { onLogin?.({ action: 'message', label: 'message this host' }); return; }
    setContactBusy(true); setContactError('');
    try {
      const { data, error: failure } = await supabase.rpc('start_stay_conversation', { p_listing: stay.id });
      if (failure) throw failure;
      onConversation?.(data);
    } catch (failure) {
      setContactError(stayError(failure));
    } finally {
      setContactBusy(false);
    }
  }

  if (loading) return <section className="platform-page"><p role="status">Opening this place…</p></section>;
  if (error || !stay) {
    return (
      <section className="platform-page">
        <button className="back-button" onClick={() => onNavigate?.('Stays')}>← Back to stays</button>
        <div className="empty-state"><Icon name="home" size={44} /><h1>Place not available</h1><p>{error || 'This listing may have been paused or removed.'}</p><button className="primary-button" onClick={() => onNavigate?.('Stays')}>Browse other places</button></div>
      </section>
    );
  }

  const photos = Array.isArray(stay.photos) ? stay.photos : [];
  const isOwner = user?.id === stay.owner_id;
  const whatsapp = String(stay.host_whatsapp || '').replace(/\D/g, '');
  const facts = [
    [stay.capacity_guests, stay.capacity_guests === 1 ? 'guest' : 'guests'],
    [stay.bedrooms, stay.bedrooms === 1 ? 'bedroom' : 'bedrooms'],
    [stay.beds, stay.beds === 1 ? 'bed' : 'beds'],
    [stay.bathrooms, stay.bathrooms === 1 ? 'bathroom' : 'bathrooms'],
  ].filter(([value]) => Number(value) > 0);

  return (
    <section className="platform-page stay-detail">
      <button className="back-button" onClick={() => onNavigate?.('Stays')}>← Back to stays</button>
      <div className="stay-detail-grid">
        <div className="stay-detail-gallery">
          <div className="stay-detail-main">
            {photos.length ? <img src={photos[activePhoto] || photos[0]} alt="" /> : <div className="stay-placeholder"><Icon name="home" size={64} /></div>}
          </div>
          {photos.length > 1 && (
            <div className="stay-detail-thumbs">
              {photos.map((url, index) => (
                <button type="button" key={url} className={index === activePhoto ? 'active' : ''} onClick={() => setActivePhoto(index)} aria-label={`Photo ${index + 1}`}>
                  <img src={url} alt="" loading="lazy" />
                </button>
              ))}
            </div>
          )}
        </div>

        <div className="stay-detail-info">
          <span className="eyebrow">{accommodationTypeLabel(stay.property_type)}</span>
          <h1>{stay.title}</h1>
          <p className="stay-location"><Icon name="pin" size={15} /> {stayPlace(stay)}</p>
          <strong className="stay-detail-price">{stayPriceLabel(stay)}</strong>
          <p className="muted">{stayAvailabilityLabel(stay)} · minimum {stay.minimum_stay} {stay.minimum_stay === 1 ? 'night' : 'nights'}</p>

          {facts.length > 0 && (
            <div className="stay-facts">
              {facts.map(([value, label]) => <span key={label}><strong>{value}</strong> {label}</span>)}
            </div>
          )}

          <div className="stay-host">
            <Icon name="user" size={20} />
            <span>Hosted by <strong>{stay.host_name || stay.organisation_name || 'a ZamNexus host'}</strong>{stay.organisation_name && stay.host_name ? ` · ${stay.organisation_name}` : ''}</span>
          </div>

          {isOwner ? (
            <div className="setup-notice"><strong>This is your place</strong><p>Open Stays to edit the details, photos or availability.</p><button className="primary-button" onClick={() => onNavigate?.('Stays')}>Manage my place</button></div>
          ) : (
            <div className="stay-contact">
              <h2>Ask about this place</h2>
              <button className="primary-button" disabled={contactBusy} onClick={messageHost}>{contactBusy ? 'Opening messages…' : 'Message the host'}</button>
              {whatsapp && <a className="secondary-button" href={`https://wa.me/${whatsapp}?text=${encodeURIComponent(`Hi, is "${stay.title}" still available?`)}`} target="_blank" rel="noopener noreferrer">WhatsApp the host</a>}
              {stay.host_phone && <a className="text-button" href={`tel:${stay.host_phone}`}>Call {stay.host_phone}</a>}
              {stay.host_email && <a className="text-button" href={`mailto:${stay.host_email}?subject=${encodeURIComponent(`Enquiry about ${stay.title}`)}`}>Email the host</a>}
              {contactError && <p role="alert">{contactError}</p>}
              <small>Confirm availability, the final price and check-in arrangements directly with the host before travelling.</small>
            </div>
          )}
        </div>
      </div>

      <section className="stay-detail-copy">
        <h2>About this place</h2>
        <p className="stay-description">{stay.description}</p>
        {Array.isArray(stay.facilities) && stay.facilities.length > 0 && (
          <><h2>Facilities</h2><ul className="stay-facility-list">{stay.facilities.map(facility => <li key={facility}>{facility}</li>)}</ul></>
        )}
      </section>

      {units.length > 0 && (
        <section className="stay-units">
          <h2>Rooms and options</h2>
          <p className="muted">The host manages these spaces individually. Contact them to confirm which option is free.</p>
          <div className="stay-unit-grid">
            {units.map(unit => (
              <article className="stay-unit" key={unit.id}>
                {Array.isArray(unit.photos) && unit.photos[0] && <img src={unit.photos[0]} alt="" loading="lazy" />}
                <div>
                  <strong>{unit.name}</strong>
                  <span className="muted">{unitTypeLabel(unit.unit_type)} · {unit.capacity} guests{unit.floor ? ` · floor ${unit.floor}` : ''}{unit.section ? ` · ${unit.section}` : ''}</span>
                  <span className="stay-price">{money(unit.price)} {pricePeriodLabel(unit.price_period)}</span>
                  {Array.isArray(unit.amenities) && unit.amenities.length > 0 && <small>{unit.amenities.slice(0, 4).join(' · ')}</small>}
                </div>
              </article>
            ))}
          </div>
        </section>
      )}

      {moreStays.length > 0 && (
        <section className="stay-units stay-more">
          <h2>More places in {stay.city}</h2>
          <p className="muted">Other published stays in the same city.</p>
          <div className="stay-unit-grid">
            {moreStays.map(row => (
              <article className="stay-unit" key={row.id}>
                {Array.isArray(row.photos) && row.photos[0] && <img src={row.photos[0]} alt="" loading="lazy" />}
                <div>
                  <strong>{row.title}</strong>
                  <span className="muted">{stayPlace(row)}</span>
                  <span className="stay-price">{stayPriceLabel(row)}</span>
                  <button type="button" className="text-button" onClick={() => onOpenStay?.(row.slug)}>View place</button>
                </div>
              </article>
            ))}
          </div>
        </section>
      )}

      <div className="stay-detail-footer">
        <button className="secondary-button" onClick={() => onNavigate?.('Stays')}>Explore more places</button>
        <button className="text-button" onClick={() => onNavigate?.('Home')}>Back to ZamNexus marketplace</button>
      </div>
    </section>
  );
}

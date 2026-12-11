import { useEffect, useRef, useState } from 'react';
import { supabase } from '../supabase';
import { Icon } from './Design';
import { useScopedSearch } from '../lib/useScopedSearch';
import { money } from '../lib/listings';
import { uploadPublicImage } from '../lib/publicMedia';
import {
  accommodationTypes, pricePeriods, availabilityModes, contactMethods, facilityOptions,
  accommodationTypeLabel, stayPriceLabel, stayPlace, stayCapacity, stayAvailabilityLabel,
  stayInput, stayError, unitTypeLabel, pricePeriodLabel,
} from '../lib/accommodation';

const blankAdvanced = { units: [], bookings: [], tasks: [], staff: [], loading: false };

function StayCard({ stay, onOpen }) {
  const photo = Array.isArray(stay.photos) ? stay.photos[0] : '';
  return (
    <article className="stay-card">
      <button type="button" className="stay-card-open" onClick={() => onOpen(stay.slug)} aria-label={`Open ${stay.title}`}>
        <span className="stay-media">
          {photo ? <img src={photo} alt="" loading="lazy" decoding="async" /> : <span className="stay-placeholder"><Icon name="home" size={38} /></span>}
          <span className="stay-type-chip">{accommodationTypeLabel(stay.property_type)}</span>
        </span>
        <span className="stay-body">
          <strong className="stay-title">{stay.title}</strong>
          <span className="stay-location"><Icon name="pin" size={13} /> {stayPlace(stay)}</span>
          <span className="stay-meta">{stayCapacity(stay)}</span>
          {Array.isArray(stay.facilities) && stay.facilities.length > 0 && (
            <span className="stay-facilities-line">{stay.facilities.slice(0, 3).join(' · ')}</span>
          )}
          <span className="stay-price">{stayPriceLabel(stay)}</span>
          <span className="stay-availability">{stayAvailabilityLabel(stay)}</span>
        </span>
      </button>
    </article>
  );
}

function AdvancedStay({ stay, onError, operations = false }) {
  const [data, setData] = useState(blankAdvanced);
  const [revision, setRevision] = useState(0);
  const [busy, setBusy] = useState(false);
  const [opsError, setOpsError] = useState('');

  useEffect(() => {
    let active = true;
    setData(current => ({ ...current, loading: true }));
    setOpsError('');
    const empty = Promise.resolve({ data: [], error: null });
    Promise.all([
      supabase.from('accommodation_units').select('*').eq('listing_id', stay.id).order('sort_order', { ascending: true }),
      operations ? supabase.from('accommodation_bookings').select('*').eq('listing_id', stay.id).order('check_in', { ascending: true }) : empty,
      operations ? supabase.from('accommodation_tasks').select('*').eq('listing_id', stay.id).order('created_at', { ascending: false }) : empty,
      operations ? supabase.from('accommodation_staff').select('*').eq('listing_id', stay.id).order('created_at', { ascending: true }) : empty,
    ]).then(([units, bookings, tasks, staff]) => {
      if (!active) return;
      if (units.error) onError('Rooms could not be loaded. Refresh before retrying.');
      else if (operations && [bookings, tasks, staff].some(result => result.error)) setOpsError('Rooms loaded. Some booking or operations details could not be loaded.');
      setData({
        units: units.error ? [] : units.data ?? [],
        bookings: bookings.error ? [] : bookings.data ?? [],
        tasks: tasks.error ? [] : tasks.data ?? [],
        staff: staff.error ? [] : staff.data ?? [],
        loading: false,
      });
    }).catch(() => {
      if (active) { onError('Rooms could not be loaded.'); setData({ ...blankAdvanced, loading: false }); }
    });
    return () => { active = false; };
  }, [stay.id, revision, onError, operations]);

  function refresh() { setRevision(value => value + 1); }

  async function run(work, message) {
    if (busy) return;
    setBusy(true);
    try {
      const result = await work();
      if (result?.error) throw result.error;
      refresh();
      if (message) onError(message);
    } catch (failure) {
      onError(stayError(failure));
    } finally {
      setBusy(false);
    }
  }

  async function addUnit(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    await run(() => supabase.rpc('save_accommodation_unit', { p_payload: { listing_id: stay.id, ...values } }));
    form.reset();
  }

  async function addBooking(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    await run(() => supabase.rpc('save_accommodation_booking', {
      p_payload: { listing_id: stay.id, ...values, unit_id: values.unit_id || null },
    }));
    form.reset();
  }

  async function addTask(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    await run(() => supabase.rpc('save_accommodation_task', { p_payload: { listing_id: stay.id, ...values } }));
    form.reset();
  }

  async function addStaff(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    await run(() => supabase.rpc('save_accommodation_staff', { p_payload: { listing_id: stay.id, ...values } }));
    form.reset();
  }

  return (
    <section className="stay-advanced">
      <div className="stay-advanced-head">
        <div><span className="eyebrow">ROOMS</span><h3>Rooms and availability</h3></div>
        <span className="muted">{data.units.length} {data.units.length === 1 ? 'room' : 'rooms'}{operations ? ` · ${data.bookings.length} bookings` : ''}</span>
      </div>
      {data.loading && <p role="status">Loading rooms…</p>}
      {opsError && <p role="status" className="muted">{opsError}</p>}

      {operations && <div className="stay-report">
        <span><strong>{data.units.filter(unit => unit.status === 'active').length}</strong><small>active rooms</small></span>
        <span><strong>{data.bookings.filter(booking => ['confirmed', 'checked_in'].includes(booking.status)).length}</strong><small>confirmed stays</small></span>
        <span><strong>{data.tasks.filter(task => task.status !== 'done').length}</strong><small>open tasks</small></span>
        <span><strong>{data.staff.filter(member => member.active).length}</strong><small>staff with access</small></span>
      </div>}

      <details className="stay-advanced-panel" open>
        <summary>Rooms <span className="muted">({data.units.length})</span></summary>
        <div className="stay-advanced-list">
          {data.units.map(unit => (
            <article className="stay-advanced-row" key={unit.id}>
              <div><strong>{unit.name}</strong><span className="muted"> · {unitTypeLabel(unit.unit_type)} · up to {unit.capacity} guests</span><p>{money(unit.price)} {pricePeriodLabel(unit.price_period)}{unit.floor ? ` · floor ${unit.floor}` : ''}{unit.section ? ` · ${unit.section}` : ''}</p></div>
              <button type="button" className="text-button" disabled={busy} onClick={() => run(() => supabase.rpc('delete_accommodation_unit', { p_unit: unit.id }))}>Remove</button>
            </article>
          ))}
          {!data.units.length && <p className="muted">No rooms yet. A whole-place listing does not need one. Add each room, suite or whole-place option guests can choose.</p>}
        </div>
        <form className="module-form stay-inline-form" onSubmit={addUnit}>
          <label>Room name<input name="name" required minLength={2} maxLength={120} placeholder="e.g. Garden room 1" /></label>
          <label>Type<select name="unit_type" defaultValue="room"><option value="room">Room</option><option value="suite">Suite</option><option value="apartment">Apartment</option><option value="bed">Bed</option><option value="whole_property">Whole property</option><option value="pitch">Pitch</option></select></label>
          <div className="form-columns">
            <label>Capacity<input name="capacity" type="number" min="1" max="30" defaultValue="1" /></label>
            <label>Price (ZMW)<input name="price" type="number" min="0" step="0.01" required /></label>
            <label>Period<select name="price_period" defaultValue="night">{pricePeriods.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
          </div>
          <button className="secondary-button" disabled={busy}>Add room</button>
        </form>
      </details>

      {!operations && <p className="muted">Bookings, maintenance and staff are off. Tick advanced operations in the form above when you need them.</p>}

      {operations && <>
      <details className="stay-advanced-panel">
        <summary>Bookings and check-in <span className="muted">({data.bookings.length})</span></summary>
        <div className="stay-advanced-list">
          {data.bookings.map(booking => (
            <article className="stay-advanced-row" key={booking.id}>
              <div><strong>{booking.guest_name}</strong><span className="muted"> · {booking.check_in} → {booking.check_out} · {booking.guests} guests</span><p>{booking.guest_phone || 'No phone shared'}</p></div>
              <label>Status<select value={booking.status} disabled={busy} onChange={event => run(() => supabase.rpc('set_accommodation_booking_status', { p_booking: booking.id, p_status: event.target.value }))}>
                <option value="enquiry">Enquiry</option><option value="confirmed">Confirmed</option><option value="checked_in">Checked in</option><option value="checked_out">Checked out</option><option value="cancelled">Cancelled</option>
              </select></label>
            </article>
          ))}
          {!data.bookings.length && <p className="muted">No bookings recorded yet.</p>}
        </div>
        <form className="module-form stay-inline-form" onSubmit={addBooking}>
          <label>Guest name<input name="guest_name" required minLength={2} maxLength={120} /></label>
          <label>Guest phone<input name="guest_phone" maxLength={40} placeholder="+260…" /></label>
          <label>Room (optional)<select name="unit_id" defaultValue=""><option value="">Whole place / not assigned</option>{data.units.map(unit => <option value={unit.id} key={unit.id}>{unit.name}</option>)}</select></label>
          <div className="form-columns">
            <label>Check-in<input name="check_in" type="date" required /></label>
            <label>Check-out<input name="check_out" type="date" required /></label>
            <label>Guests<input name="guests" type="number" min="1" max="30" defaultValue="1" /></label>
            <label>Status<select name="status" defaultValue="enquiry"><option value="enquiry">Enquiry</option><option value="confirmed">Confirmed</option></select></label>
          </div>
          <button className="secondary-button" disabled={busy}>Save booking</button>
        </form>
      </details>

      <details className="stay-advanced-panel">
        <summary>Maintenance <span className="muted">({data.tasks.filter(task => task.status !== 'done').length} open)</span></summary>
        <div className="stay-advanced-list">
          {data.tasks.map(task => (
            <article className="stay-advanced-row" key={task.id}>
              <div><strong>{task.title}</strong><span className="muted"> · {task.priority} · {task.status}</span>{task.due_date && <p>Due {task.due_date}</p>}</div>
              {task.status !== 'done' && <button type="button" className="text-button" disabled={busy} onClick={() => run(() => supabase.rpc('save_accommodation_task', { p_payload: { id: task.id, listing_id: stay.id, unit_id: task.unit_id, title: task.title, details: task.details, due_date: task.due_date, priority: task.priority, status: 'done' } }))}>Mark done</button>}
            </article>
          ))}
          {!data.tasks.length && <p className="muted">No maintenance items.</p>}
        </div>
        <form className="module-form stay-inline-form" onSubmit={addTask}>
          <label>Task<input name="title" required minLength={2} maxLength={160} placeholder="e.g. Service the generator" /></label>
          <div className="form-columns">
            <label>Due date<input name="due_date" type="date" /></label>
            <label>Priority<select name="priority" defaultValue="normal"><option value="low">Low</option><option value="normal">Normal</option><option value="high">High</option></select></label>
          </div>
          <label>Details<textarea name="details" maxLength={2000} rows={2} /></label>
          <button className="secondary-button" disabled={busy}>Add task</button>
        </form>
      </details>

      <details className="stay-advanced-panel">
        <summary>Staff permissions <span className="muted">({data.staff.length})</span></summary>
        <div className="stay-advanced-list">
          {data.staff.map(member => (
            <article className="stay-advanced-row" key={member.user_id}>
              <div><strong>{member.user_id.slice(0, 8)}…</strong><span className="muted"> · {member.role}{member.active ? '' : ' · inactive'}</span></div>
              <button type="button" className="text-button" disabled={busy} onClick={() => run(() => supabase.rpc('remove_accommodation_staff', { p_listing: stay.id, p_user: member.user_id }))}>Remove</button>
            </article>
          ))}
          {!data.staff.length && <p className="muted">No staff added. The owner always keeps full access.</p>}
        </div>
        <form className="module-form stay-inline-form" onSubmit={addStaff}>
          <label>Staff email<input name="email" type="email" required placeholder="Their ZamNexus account email" /></label>
          <label>Role<select name="role" defaultValue="viewer"><option value="manager">Manager</option><option value="front_desk">Front desk</option><option value="housekeeping">Housekeeping</option><option value="maintenance">Maintenance</option><option value="viewer">Viewer</option></select></label>
          <button className="secondary-button" disabled={busy}>Add staff member</button>
        </form>
      </details>
      </>}
    </section>
  );
}

export default function AccommodationMarketplace({ user, onLogin, onNavigate, initialSearch = '', onOpenStay }) {
  const [capability, setCapability] = useState({ loading: true, ready: false, missing: false });
  const [publicStays, setPublicStays] = useState([]);
  const [mine, setMine] = useState([]);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [search, setSearch] = useScopedSearch(initialSearch, 'Stays');
  const [typeFilter, setTypeFilter] = useState('');
  const [editor, setEditor] = useState(null);
  const [photos, setPhotos] = useState([]);
  const [uploading, setUploading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [advancedOn, setAdvancedOn] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const editorRef = useRef(null);

  useEffect(() => {
    let active = true;
    supabase.rpc('stage3_capabilities').then(({ data, error: failure }) => {
      if (!active) return;
      if (failure) {
        setCapability({ loading: false, ready: false, missing: failure.code === 'PGRST202' || failure.code === '42883' });
        return;
      }
      setCapability({ loading: false, ready: data?.accommodation === true, missing: data?.accommodation !== true });
    }).catch(() => { if (active) setCapability({ loading: false, ready: false, missing: false }); });
    return () => { active = false; };
  }, []);

  useEffect(() => {
    if (capability.loading) return;
    if (!capability.ready) { setLoaded(true); return; }
    let active = true;
    const published = supabase.from('public_accommodation_listings').select('*').order('published_at', { ascending: false }).limit(80);
    const owned = user?.id
      ? supabase.from('accommodation_listings').select('*').eq('owner_id', user.id).order('created_at', { ascending: false }).limit(40)
      : Promise.resolve({ data: [], error: null });
    Promise.all([published, owned]).then(([publicResult, ownedResult]) => {
      if (!active) return;
      if (publicResult.error) setError('Places could not be loaded right now.');
      setPublicStays(publicResult.data ?? []);
      setMine(ownedResult.data ?? []);
    }).catch(() => { if (active) setError('Places could not be loaded right now.'); })
      .finally(() => { if (active) setLoaded(true); });
    return () => { active = false; };
  }, [capability.loading, capability.ready, user?.id, refresh]);

  function openEditor(row = null) {
    setError(''); setNotice(''); setEditor({ existing: row }); setPhotos(Array.isArray(row?.photos) ? row.photos : []);
    setAdvancedOn(!!row?.advanced_enabled);
    window.setTimeout(() => editorRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 0);
  }

  function closeEditor() { setEditor(null); setPhotos([]); setAdvancedOn(false); setError(''); }

  async function addPhotos(fileList) {
    if (uploading) return;
    const files = Array.from(fileList ?? []);
    if (!files.length) return;
    if (photos.length + files.length > 12) { setError('Use up to 12 photos.'); return; }
    setUploading(true); setError('');
    try {
      const next = [...photos];
      for (const file of files) next.push(await uploadPublicImage(user, file, 'stays'));
      setPhotos(next);
    } catch (failure) {
      setError(failure.message);
    } finally {
      setUploading(false);
    }
  }

  async function save(event) {
    event.preventDefault();
    if (busy || uploading) return;
    const values = Object.fromEntries(new FormData(event.currentTarget));
    values.facilities = new FormData(event.currentTarget).getAll('facilities');
    values.advanced_enabled = advancedOn;
    setBusy(true); setError(''); setNotice('');
    try {
      const payload = stayInput(values, editor?.existing, photos);
      const { data, error: failure } = await supabase.rpc('save_accommodation_listing', { p_payload: payload });
      if (failure) throw failure;
      setNotice(payload.status === 'published' ? 'Published. Your place is now in Stays.' : payload.status === 'paused' ? 'Saved and paused.' : 'Saved as a draft.');
      setEditor({ existing: data });
      setPhotos(Array.isArray(data?.photos) ? data.photos : photos);
      setAdvancedOn(!!data?.advanced_enabled);
      setRefresh(value => value + 1);
    } catch (failure) {
      setError(failure?.message || stayError(failure));
    } finally {
      setBusy(false);
    }
  }

  async function togglePublish(row, publish) {
    setError(''); setNotice('');
    const { error: failure } = await supabase.rpc('publish_accommodation_listing', { p_listing: row.id, p_published: publish });
    if (failure) { setError(stayError(failure)); return; }
    setNotice(publish ? 'Published.' : 'Paused. The listing keeps its details and URL.');
    setRefresh(value => value + 1);
  }

  async function remove(row) {
    if (!window.confirm(`Delete "${row.title}"? This cannot be undone.`)) return;
    setError('');
    const { error: failure } = await supabase.rpc('delete_accommodation_listing', { p_listing: row.id });
    if (failure) { setError(stayError(failure)); return; }
    setNotice('Deleted.');
    if (editor?.existing?.id === row.id) closeEditor();
    setRefresh(value => value + 1);
  }

  const term = search.trim().toLowerCase();
  const matches = publicStays.filter(stay =>
    (!typeFilter || stay.property_type === typeFilter)
    && [stay.title, stay.city, stay.area, stay.province, stay.description, ...(stay.facilities || [])].join(' ').toLowerCase().includes(term)
  );
  const existing = editor?.existing ?? null;

  return (
    <section className="platform-page stay-directory">
      <header className="vertical-hero stay-hero">
        <span className="eyebrow">ZAMNEXUS ACCOMMODATION</span>
        <h1>Find a place to stay.</h1>
        <p>Houses, apartments, holiday homes, cottages and rooms let directly by local hosts. Publish one place in minutes and add individual rooms whenever you need them.</p>
        <div className="listing-actions">
          <button className="primary-button" onClick={() => user ? openEditor() : onLogin?.({ action: 'publish', label: 'list your accommodation' })}>
            {user ? 'List your place' : 'Sign in to list your place'}
          </button>
          <button className="text-button" onClick={() => onNavigate?.('Property')}>Property sales and long-term rentals →</button>
        </div>
      </header>

      {capability.loading && <p role="status">Checking accommodation availability…</p>}
      {!capability.loading && !capability.ready && (
        <div className="stay-unavailable"><strong>Accommodation is not open yet</strong><p>The accommodation backend is not available on this deployment. Stay browsing and publishing will open after it is enabled.</p></div>
      )}

      {error && <p role="alert">{error}</p>}
      {notice && <p role="status" className="muted">{notice}</p>}

      {capability.ready && user && mine.length > 0 && (
        <section className="stay-owner">
          <div className="stay-owner-head"><div><span className="eyebrow">YOUR PLACES</span><h2>Manage what you have listed</h2></div><button className="secondary-button" onClick={() => openEditor()}>Add another place</button></div>
          <div className="stay-owner-grid">
            {mine.map(row => (
              <article className="stay-owner-card" key={row.id}>
                <div className="stay-owner-media">{Array.isArray(row.photos) && row.photos[0] ? <img src={row.photos[0]} alt="" loading="lazy" /> : <span className="stay-placeholder"><Icon name="home" size={28} /></span>}</div>
                <div className="stay-owner-info">
                  <strong>{row.title}</strong>
                  <span className={`stay-status stay-status-${row.status}`}>{row.status === 'published' ? 'Published' : row.status === 'paused' ? 'Paused' : 'Draft'}</span>
                  <span className="muted">{stayPlace(row)} · {stayPriceLabel(row)}</span>
                  <div className="stay-owner-actions">
                    <button className="text-button" onClick={() => openEditor(row)}>Edit</button>
                    {row.status === 'published'
                      ? <><button className="text-button" onClick={() => onOpenStay?.(row.slug)}>View public page</button><button className="text-button" onClick={() => togglePublish(row, false)}>Pause</button></>
                      : <button className="text-button" onClick={() => togglePublish(row, true)}>Publish</button>}
                    <button className="text-button stay-danger" onClick={() => remove(row)}>Delete</button>
                  </div>
                </div>
              </article>
            ))}
          </div>
        </section>
      )}

      {editor && (
        <section className="stay-editor" ref={editorRef}>
          <div className="stay-editor-head">
            <div><span className="eyebrow">{existing ? 'EDIT YOUR PLACE' : 'NEW PLACE'}</span><h2>{existing ? existing.title : 'List a place to stay'}</h2></div>
            <button className="text-button" onClick={closeEditor}>Close</button>
          </div>
          <form className="module-form stay-form" onSubmit={save}>
            <div className="form-columns">
              <label>What are you renting?<select name="property_type" defaultValue={existing?.property_type || 'entire_house'}>{accommodationTypes.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
              <label>Visibility<select name="status" defaultValue={existing?.status || 'draft'}><option value="draft">Save as draft</option><option value="published">Publish now</option><option value="paused">Paused</option></select></label>
            </div>
            <label>Listing title<input name="title" required minLength={3} maxLength={140} defaultValue={existing?.title || ''} placeholder="e.g. Quiet garden cottage in Kabulonga" /></label>
            <label>Description<textarea name="description" required minLength={20} maxLength={6000} rows={5} defaultValue={existing?.description || ''} placeholder="Describe the place, the neighbourhood, check-in arrangements and anything a guest should know." /></label>
            <div className="form-columns">
              <label>Province<input name="province" maxLength={80} defaultValue={existing?.province || ''} placeholder="e.g. Lusaka" /></label>
              <label>Town / city<input name="city" required minLength={2} maxLength={120} defaultValue={existing?.city || ''} placeholder="e.g. Lusaka" /></label>
              <label>Area / neighbourhood<input name="area" maxLength={120} defaultValue={existing?.area || ''} placeholder="e.g. Kabulonga" /></label>
            </div>
            <div className="form-columns">
              <label>Price (ZMW)<input name="price" type="number" min="0" step="0.01" required defaultValue={existing?.price ?? ''} /></label>
              <label>Price period<select name="price_period" defaultValue={existing?.price_period || 'night'}>{pricePeriods.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
              <label>Minimum stay (nights)<input name="minimum_stay" type="number" min="1" max="365" defaultValue={existing?.minimum_stay ?? 1} /></label>
            </div>
            <div className="form-columns">
              <label>Guests<input name="capacity_guests" type="number" min="1" max="50" defaultValue={existing?.capacity_guests ?? 1} /></label>
              <label>Bedrooms<input name="bedrooms" type="number" min="0" max="50" defaultValue={existing?.bedrooms ?? 0} /></label>
              <label>Beds<input name="beds" type="number" min="0" max="100" defaultValue={existing?.beds ?? 0} /></label>
              <label>Bathrooms<input name="bathrooms" type="number" min="0" max="50" defaultValue={existing?.bathrooms ?? 0} /></label>
            </div>

            <fieldset className="stay-facilities">
              <legend>Facilities</legend>
              <div className="stay-chip-grid">
                {facilityOptions.map(value => <label className="stay-chip" key={value}><input type="checkbox" name="facilities" value={value} defaultChecked={(existing?.facilities || []).includes(value)} />{value}</label>)}
              </div>
            </fieldset>

            <fieldset className="stay-photo-field">
              <legend>Photos <span className="muted">({photos.length}/12)</span></legend>
              <div className="stay-photo-grid">
                {photos.map((url, index) => (
                  <div className="stay-photo" key={url}>
                    <img src={url} alt="" loading="lazy" />
                    <button type="button" aria-label="Remove photo" onClick={() => setPhotos(current => current.filter((_, position) => position !== index))}>×</button>
                  </div>
                ))}
                {photos.length < 12 && (
                  <label className="stay-photo-add">
                    <Icon name="grid" size={20} />
                    <span>{uploading ? 'Uploading…' : 'Add photo'}</span>
                    <input type="file" accept="image/jpeg,image/png,image/webp" multiple hidden disabled={uploading || busy} onChange={event => { addPhotos(event.target.files); event.target.value = ''; }} />
                  </label>
                )}
              </div>
              <small>JPG, PNG or WebP up to 5 MB each. At least one photo is required before publishing.</small>
            </fieldset>

            <div className="form-columns">
              <label>Availability<select name="availability_mode" defaultValue={existing?.availability_mode || 'contact'}>{availabilityModes.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
              <label>First available date<input name="available_from" type="date" defaultValue={existing?.available_from || ''} /></label>
              <label>Preferred contact<select name="contact_method" defaultValue={existing?.contact_method || 'message'}>{contactMethods.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
            </div>

            <label className="consent-row"><input type="checkbox" checked={advancedOn} onChange={event => setAdvancedOn(event.target.checked)} /> Also manage bookings, maintenance and staff</label>
            <p className="muted">Rooms and their prices are always available above. The public link never changes when you turn on advanced operations.</p>

            <div className="listing-actions">
              <button className="primary-button" disabled={busy || uploading}>{busy ? 'Saving…' : existing ? 'Save changes' : 'Save place'}</button>
              <button type="button" className="text-button" onClick={closeEditor}>Cancel</button>
            </div>
          </form>
          {existing?.id && <AdvancedStay stay={existing} operations={advancedOn} onError={setError} />}
          {!existing?.id && <p className="muted">Save this place once, then add rooms and availability here.</p>}
        </section>
      )}

      {capability.ready && (
        <>
          <div className="listing-filters stay-filters">
            <label>Search places<input value={search} onChange={event => setSearch(event.target.value)} placeholder="Town, area, facilities or name" /></label>
            <label>Type<select value={typeFilter} onChange={event => setTypeFilter(event.target.value)}><option value="">All types</option>{accommodationTypes.map(item => <option value={item.value} key={item.value}>{item.label}</option>)}</select></label>
            {search && <button className="text-button" onClick={() => setSearch('')}>Clear search</button>}
          </div>
          <p className="muted">{matches.length} {matches.length === 1 ? 'place' : 'places'} available</p>
          {!loaded ? <p role="status">Loading places…</p> : matches.length ? (
            <div className="stay-grid">{matches.map(stay => <StayCard key={stay.id} stay={stay} onOpen={slug => onOpenStay?.(slug)} />)}</div>
          ) : (
            <div className="empty-state">
              <Icon name="home" size={44} />
              <h2>{term || typeFilter ? 'No places match that search' : 'No places are published yet'}</h2>
              <p>{term || typeFilter ? 'Try another town, type or facility.' : 'Be the first host to publish a house, apartment, cottage or room on ZamNexus.'}</p>
              {!term && !typeFilter && <button className="primary-button" onClick={() => user ? openEditor() : onLogin?.({ action: 'publish', label: 'list your accommodation' })}>List your place</button>}
            </div>
          )}
        </>
      )}
    </section>
  );
}

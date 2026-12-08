// Control Centre data access. Authorisation is always server-side; these helpers
// only shape requests and errors. Pure helpers live in adminHelpers.js so they
// can be unit-tested without the Supabase client.
import {supabase} from '../supabase';
import {ADMIN_ACTIONS, PAGE_SIZE} from './adminHelpers';

export {
  ADMIN_ACTIONS,
  PAGE_SIZE,
  auditExportFilename,
  can,
  canRun,
  formatDate,
  formatMinor,
  friendlyAdminError,
  newIdempotencyKey,
  parseAmountToMinor,
  settingsPatch,
  slugify,
  statusTone,
} from './adminHelpers';

async function rpc(name, params) {
  const {data, error} = await supabase.rpc(name, params);
  if (error) throw error;
  return data;
}

export async function adminQuery(section, {search = '', limit = PAGE_SIZE, offset = 0} = {}) {
  const data = await rpc('admin_query', {
    p_section: section,
    p_search: String(search ?? ''),
    p_limit: Math.max(1, Math.min(100, Number(limit) || PAGE_SIZE)),
    p_offset: Math.max(0, Number(offset) || 0),
  });
  if (!data || !Array.isArray(data.rows)) {
    throw new Error('The server returned an unexpected section payload.');
  }
  return {
    rows: data.rows,
    total: Number.isFinite(Number(data.total)) ? Number(data.total) : data.rows.length,
  };
}

export async function adminCommand(action, payload = {}) {
  if (!ADMIN_ACTIONS[action]) throw new Error('Unknown administrative action.');
  const data = await rpc('admin_command', {p_action: action, p_payload: payload});
  if (!data || data.ok !== true) throw new Error('The server did not confirm the action.');
  return data;
}

export async function adminSupportThread(ticketId) {
  const data = await rpc('admin_support_thread', {p_ticket: ticketId});
  if (!data || !data.ticket) throw new Error('The support thread could not be read.');
  return {ticket: data.ticket, events: Array.isArray(data.events) ? data.events : []};
}

export async function adminContactReveal(userId, reason) {
  const data = await rpc('admin_contact_reveal', {p_user: userId, p_reason: reason});
  if (!data) throw new Error('Contact details could not be revealed.');
  return data;
}

export async function adminAuditExport({fromDays = 30, limit = 1000} = {}) {
  const to = new Date();
  const from = new Date(to.getTime() - Math.max(1, Number(fromDays) || 30) * 86400000);
  const data = await rpc('admin_audit_export', {
    p_from: from.toISOString(),
    p_to: to.toISOString(),
    p_limit: Math.max(1, Math.min(20000, Number(limit) || 1000)),
  });
  if (!data || !Array.isArray(data.rows)) throw new Error('The audit export returned no rows.');
  return data.rows;
}

// Publication is a separate, audited action rather than part of admin_command,
// so the approval step cannot be triggered by accident with a generic call.
export async function adminBusinessChannelState() {
  const data = await rpc('admin_business_channel_state');
  if (!data || typeof data !== 'object') throw new Error('The public directory state could not be read.');
  return {
    publishProfiles: data.publish_profiles === true,
    verifiedCount: Number(data.verified_count) || 0,
    publishedCount: Number(data.published_count) || 0,
  };
}

export async function adminBusinessChannel(enabled, reason) {
  const data = await rpc('admin_business_channel', {p_payload: {enabled: Boolean(enabled), reason}});
  if (!data || data.ok !== true) throw new Error('The public directory change was not confirmed.');
  return data;
}

export async function adminBusinessPublish(action, organisationId, reason) {
  if (!['publish', 'unpublish'].includes(action)) throw new Error('Unknown publication action.');
  const data = await rpc('admin_business_publish', {
    p_payload: {action, organisation_id: organisationId, reason},
  });
  if (!data || data.ok !== true) throw new Error('The publication change was not confirmed.');
  return data;
}

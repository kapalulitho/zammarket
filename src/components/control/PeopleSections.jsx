import {useEffect, useState} from 'react';
import {
  ActionDialog, Badge, DataTable, ErrorState, Loading, Notice, Pager,
  Panel, SectionHeader, Toolbar,
} from './ControlUi';
import {REASON_FIELD} from './fields';
import {
  adminBusinessChannel, adminBusinessChannelState, adminBusinessPublish,
  adminContactReveal, formatDate, friendlyAdminError, statusTone,
} from '../../lib/adminApi';
import {useAdminAction, useAdminSection} from '../../lib/useAdminData';

function SectionState({section, children}) {
  if (section.phase === 'loading' && section.rows.length === 0) return <Loading />;
  if (section.phase === 'error') return <ErrorState message={section.error} onRetry={section.reload} />;
  return children;
}

// ---------------------------------------------------------------------------
// Users
// ---------------------------------------------------------------------------
export function UsersSection({capabilities}) {
  const section = useAdminSection('users');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const [contact, setContact] = useState(null);
  const [contactBusy, setContactBusy] = useState(false);
  const [contactError, setContactError] = useState('');

  const canRestrict = capabilities.includes('users.restrict');
  const canContact = capabilities.includes('users.contact.read');

  async function revealContact(values) {
    setContactBusy(true);
    setContactError('');
    try {
      const data = await adminContactReveal(dialog.user.id, values.reason);
      setContact({...data, username: dialog.user.username || dialog.user.full_name || dialog.user.id});
      setDialog(null);
    } catch (error) {
      setContactError(friendlyAdminError(error));
    } finally {
      setContactBusy(false);
    }
  }

  const fields = dialog?.mode === 'restrict'
    ? [
        {name: 'kind', label: 'Restriction type', type: 'select', required: true, options: [
          {value: 'warning', label: 'Warning'},
          {value: 'restriction', label: 'Restriction'},
          {value: 'suspension', label: 'Suspension'},
        ]},
        REASON_FIELD,
        {name: 'expires_at', label: 'Expires on (optional)', type: 'date'},
      ]
    : dialog?.mode === 'note'
      ? [{name: 'note', label: 'Internal note', type: 'textarea', required: true, rows: 4, maxLength: 2000}]
      : dialog?.mode === 'lift'
        ? [REASON_FIELD]
        : [REASON_FIELD];

  async function submit(values) {
    if (dialog.mode === 'contact') return revealContact(values);
    if (dialog.mode === 'restrict') {
      return action.run('users.restrict', {
        user_id: dialog.user.id,
        kind: values.kind,
        reason: values.reason,
        expires_at: values.expires_at ? `${values.expires_at}T23:59:59Z` : null,
      });
    }
    if (dialog.mode === 'note') {
      return action.run('users.note', {user_id: dialog.user.id, note: values.note});
    }
    if (dialog.mode === 'lift') {
      return action.run('users.restriction.lift', {
        restriction_id: dialog.restriction.id,
        reason: values.reason,
      });
    }
    return null;
  }

  const columns = [
    {key: 'account', label: 'Account', render: row => (
      <div className="cc-entity">
        <strong>{row.username || row.full_name || 'Unnamed account'}</strong>
        <small>{row.id}</small>
        {Array.isArray(row.restrictions) && row.restrictions.length > 0 && (
          <span className="cc-tag-row">
            {row.restrictions.map(restriction => (
              <span key={restriction.id} className="cc-tag">
                {restriction.kind}
                {canRestrict && (
                  <button type="button" className="cc-tag-action" onClick={() => setDialog({mode: 'lift', user: row, restriction})}>
                    lift
                  </button>
                )}
              </span>
            ))}
          </span>
        )}
      </div>
    )},
    {key: 'email', label: 'Email', render: row => row.email_masked || '—'},
    {key: 'account_type', label: 'Type', render: row => row.account_type || '—'},
    {key: 'active_restrictions', label: 'Active', render: row => <Badge tone={row.active_restrictions > 0 ? 'danger' : 'ok'}>{row.active_restrictions > 0 ? `${row.active_restrictions} active` : 'Clear'}</Badge>},
    {key: 'created_at', label: 'Joined', render: row => formatDate(row.created_at)},
    {key: 'actions', label: '', render: row => (
      <div className="cc-row-actions">
        {canContact && <button type="button" className="cc-secondary" onClick={() => { setDialog({mode: 'contact', user: row}); setContactError(''); }}>Contact</button>}
        {canRestrict && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'restrict', user: row}); }}>Restrict</button>}
        {canRestrict && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'note', user: row}); }}>Note</button>}
      </div>
    )},
  ];

  return (
    <div>
      <SectionHeader title="Users" description="Accounts are listed with masked email. Contact details require the contact capability, a recorded reason and are audited." />
      {contact && (
        <Notice tone="info" onDismiss={() => setContact(null)}>
          Contact for {contact.username}: {contact.email || 'no email'} · {contact.phone || 'no phone'} — the reveal was audited.
        </Notice>
      )}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search name, username or email" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No accounts match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'contact' ? 'Reveal contact details'
          : dialog?.mode === 'note' ? 'Add internal note'
            : dialog?.mode === 'lift' ? 'Lift restriction' : 'Restrict account'}
        description={dialog?.mode === 'contact'
          ? 'The email and phone are returned once, recorded with your reason in the audit log.'
          : dialog?.mode === 'lift'
            ? `Lift ${dialog?.restriction?.kind} for ${dialog?.user?.username || dialog?.user?.id}.`
            : `Account ${dialog?.user?.username || dialog?.user?.id}.`}
        fields={fields}
        submitLabel={dialog?.mode === 'contact' ? 'Reveal and audit' : dialog?.mode === 'note' ? 'Save note' : dialog?.mode === 'lift' ? 'Lift' : 'Apply restriction'}
        busy={dialog?.mode === 'contact' ? contactBusy : action.busy}
        error={dialog?.mode === 'contact' ? contactError : action.error}
        onClose={() => { if (!action.busy && !contactBusy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Businesses
// ---------------------------------------------------------------------------
export function BusinessesSection({capabilities, sessionRole}) {
  const [dialog, setDialog] = useState(null);
  const [channel, setChannel] = useState(null);
  const [channelError, setChannelError] = useState('');
  const [channelRevision, setChannelRevision] = useState(0);
  const [running, setRunning] = useState(false);
  const [runError, setRunError] = useState('');
  const [runNotice, setRunNotice] = useState('');
  const section = useAdminSection('businesses');
  const action = useAdminAction(() => {
    section.reload();
    setChannelRevision(value => value + 1);
    setDialog(null);
  });
  const canVerify = capabilities.includes('businesses.verify');
  const canSwitch = capabilities.includes('settings.write') && sessionRole === 'owner';

  useEffect(() => {
    let active = true;
    adminBusinessChannelState()
      .then(value => {
        if (!active) return;
        setChannel(value);
        setChannelError('');
      })
      .catch(error => {
        if (active) setChannelError(friendlyAdminError(error));
      });
    return () => { active = false; };
  }, [channelRevision]);

  async function runTask(task, message) {
    setRunning(true);
    setRunError('');
    setRunNotice('');
    try {
      await task();
      setRunNotice(message);
      setDialog(null);
      section.reload();
      setChannelRevision(value => value + 1);
    } catch (error) {
      setRunError(friendlyAdminError(error));
    } finally {
      setRunning(false);
    }
  }

  function submit(values) {
    if (!dialog) return null;
    if (dialog.mode === 'verified' || dialog.mode === 'rejected') {
      return action.run('businesses.verify', {
        organisation_id: dialog.row.id,
        decision: dialog.mode,
        revision: Number(dialog.row.verification_revision ?? 0),
        reason: values.reason,
      });
    }
    if (dialog.mode === 'publish' || dialog.mode === 'unpublish') {
      return runTask(
        () => adminBusinessPublish(dialog.mode, dialog.row.id, values.reason),
        dialog.mode === 'publish'
          ? 'Published. The business now appears in the public directory.'
          : 'Withdrawn. The record is kept and the business is no longer public.',
      );
    }
    if (dialog.mode === 'channel') {
      return runTask(
        () => adminBusinessChannel(dialog.enabled, values.reason),
        dialog.enabled
          ? 'The public directory is on. Only verified, published businesses are visible.'
          : 'The public directory is off. Every business is hidden until it is switched on again.',
      );
    }
    return null;
  }

  const columns = [
    {key: 'name', label: 'Business', render: row => (
      <div className="cc-entity"><strong>{row.name}</strong><small>{row.id}</small></div>
    )},
    {key: 'kind', label: 'Kind', render: row => row.kind || '—'},
    {key: 'location', label: 'Location', render: row => row.location || '—'},
    {key: 'state', label: 'Verification', render: row => <Badge tone={statusTone(row.verification_state)}>{row.verification_state}</Badge>},
    {key: 'status', label: 'Public', render: row => {
      if (row.status === 'published' && row.verification_state === 'verified') return <Badge tone="ok">Published</Badge>;
      if (row.status === 'published') return <Badge tone="danger">Hidden — not verified</Badge>;
      if (row.status === 'closed') return <Badge tone="muted">Closed</Badge>;
      return <Badge tone="muted">Not public</Badge>;
    }},
    {key: 'actions', label: '', render: row => canVerify ? (
      <div className="cc-row-actions">
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'verified', row}); }}>Verify</button>
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'rejected', row}); }}>Reject</button>
        {row.verification_state === 'verified' && row.status !== 'published' && row.status !== 'closed' && (
          <button
            type="button"
            className="cc-primary"
            disabled={Boolean(channel && !channel.publishProfiles)}
            title={channel && !channel.publishProfiles ? 'Switch the public directory on first' : undefined}
            onClick={() => { setRunError(''); setRunNotice(''); setDialog({mode: 'publish', row}); }}
          >
            Publish
          </button>
        )}
        {row.status === 'published' && (
          <button type="button" className="cc-secondary" onClick={() => { setRunError(''); setRunNotice(''); setDialog({mode: 'unpublish', row}); }}>Withdraw</button>
        )}
      </div>
    ) : null},
  ];

  const dialogTitle = dialog?.mode === 'verified' ? 'Verify business'
    : dialog?.mode === 'rejected' ? 'Reject business verification'
      : dialog?.mode === 'publish' ? 'Publish business'
        : dialog?.mode === 'unpublish' ? 'Withdraw business'
          : dialog?.enabled ? 'Switch the public directory on' : 'Switch the public directory off';

  const dialogDescription = dialog?.row
    ? `${dialog.row.name} (${dialog.row.id}). Revision ${dialog.row.verification_revision ?? 0}.`
    : channel
      ? `${channel.verifiedCount} verified · ${channel.publishedCount} published. A reason is recorded in the audit log.`
      : 'A reason is recorded in the audit log.';

  return (
    <div>
      <SectionHeader title="Businesses & publication" description="Verification is a recorded decision. Publication is a second, explicit step: a verified business is only public after the directory is on and an administrator publishes it." />

      <Panel title="Public directory" description="The master switch for the public business directory. It stays off until the owner deliberately turns it on.">
        {channelError ? (
          <Notice tone="danger">{channelError} Publication controls may not be installed on this database yet.</Notice>
        ) : !channel ? (
          <p className="cc-muted" role="status">Checking the public directory…</p>
        ) : (
          <div className="cc-publish-bar">
            <div>
              <Badge tone={channel.publishProfiles ? 'ok' : 'muted'}>{channel.publishProfiles ? 'On' : 'Off'}</Badge>
              <p className="cc-muted">
                {channel.publishProfiles
                  ? 'Verified, published businesses are visible to everyone.'
                  : 'Nothing is visible publicly. Verifying or publishing a business will not make it visible until this is on.'}
              </p>
              <p className="cc-muted">{channel.verifiedCount} verified · {channel.publishedCount} published</p>
            </div>
            {canSwitch ? (
              <button
                type="button"
                className={channel.publishProfiles ? 'cc-secondary' : 'cc-primary'}
                onClick={() => { setRunError(''); setRunNotice(''); setDialog({mode: 'channel', enabled: !channel.publishProfiles}); }}
              >
                {channel.publishProfiles ? 'Switch off' : 'Switch on'}
              </button>
            ) : (
              <p className="cc-muted">Only the owner can switch the public directory.</p>
            )}
          </div>
        )}
      </Panel>

      {runNotice && <Notice tone="ok" onDismiss={() => setRunNotice('')}>{runNotice}</Notice>}
      {runError && <Notice tone="danger" onDismiss={() => setRunError('')}>{runError}</Notice>}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      {channel && !channel.publishProfiles && (
        <Notice tone="info">
          The public directory is off. Verification decisions are saved now, and a verified business can be published once the owner switches the directory on.
        </Notice>
      )}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search business or location" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No businesses match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialogTitle}
        description={dialogDescription}
        fields={[REASON_FIELD]}
        submitLabel={dialog?.mode === 'verified' ? 'Record verification'
          : dialog?.mode === 'rejected' ? 'Record rejection'
            : dialog?.mode === 'publish' ? 'Publish business'
              : dialog?.mode === 'unpublish' ? 'Withdraw business'
                : dialog?.enabled ? 'Switch on' : 'Switch off'}
        busy={dialog?.mode === 'verified' || dialog?.mode === 'rejected' ? action.busy : running}
        error={dialog?.mode === 'verified' || dialog?.mode === 'rejected' ? action.error : runError}
        onClose={() => { if (!running && !action.busy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Staff
// ---------------------------------------------------------------------------
export function StaffSection({capabilities, sessionRole}) {
  const section = useAdminSection('staff');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canManage = capabilities.includes('staff.manage');
  const isOwner = sessionRole === 'owner';

  const fields = dialog?.mode === 'grant'
    ? [
        {name: 'user_id', label: 'Account UUID', required: true, placeholder: 'Copy from the Users section'},
        {name: 'role', label: 'Role', type: 'select', required: true, options: [
          {value: 'administrator', label: 'Administrator'},
          {value: 'moderator', label: 'Moderator'},
          {value: 'support', label: 'Support'},
          {value: 'finance', label: 'Finance'},
        ]},
        REASON_FIELD,
      ]
    : [
        {name: 'role', label: 'Role', type: 'select', required: true, value: dialog?.row?.role, options: [
          {value: 'administrator', label: 'Administrator'},
          {value: 'moderator', label: 'Moderator'},
          {value: 'support', label: 'Support'},
          {value: 'finance', label: 'Finance'},
        ]},
        {name: 'enabled', label: 'Membership enabled', type: 'checkbox', value: dialog?.row?.enabled},
        REASON_FIELD,
      ];

  const columns = [
    {key: 'member', label: 'Staff member', render: row => (
      <div className="cc-entity"><strong>{row.username || row.full_name || row.user_id}</strong><small>{row.email_masked || row.user_id}</small></div>
    )},
    {key: 'role', label: 'Role', render: row => <Badge tone={row.role === 'owner' ? 'ok' : 'muted'}>{row.role}</Badge>},
    {key: 'enabled', label: 'Enabled', render: row => <Badge tone={row.enabled ? 'ok' : 'danger'}>{row.enabled ? 'Yes' : 'No'}</Badge>},
    {key: 'mfa', label: 'MFA', render: row => <Badge tone={row.mfa_required ? 'ok' : 'danger'}>{row.mfa_required ? 'Required' : 'Off'}</Badge>},
    {key: 'updated', label: 'Updated', render: row => formatDate(row.updated_at)},
    {key: 'actions', label: '', render: row => canManage && row.role !== 'owner' ? (
      <div className="cc-row-actions">
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'update', row}); }}>Change</button>
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'revoke', row}); }}>Revoke</button>
      </div>
    ) : null},
  ];

  async function submit(values) {
    if (dialog.mode === 'grant') {
      return action.run('staff.grant', {user_id: values.user_id.trim(), role: values.role, reason: values.reason});
    }
    if (dialog.mode === 'update') {
      return action.run('staff.update', {
        user_id: dialog.row.user_id,
        role: values.role,
        enabled: values.enabled,
        revision: Number(dialog.row.revision),
        reason: values.reason,
      });
    }
    return action.run('staff.revoke', {user_id: dialog.row.user_id, reason: values.reason});
  }

  return (
    <div>
      <SectionHeader title="Staff & roles" description="Memberships are server-side. Owner transfer uses the separate typed, MFA-protected action and is not available here.">
        {canManage && <button type="button" className="cc-primary" onClick={() => { action.clear(); setDialog({mode: 'grant'}); }}>Grant staff access</button>}
      </SectionHeader>
      <Notice tone="info">
        {isOwner
          ? 'Staff roles are retained for future use. Only the owner can access the Control Centre; a staff role does not grant entry.'
          : 'Only the owner can access the Control Centre.'}
      </Notice>
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search staff name, email or role" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.user_id} empty="No staff memberships yet." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'grant' ? 'Grant staff access' : dialog?.mode === 'revoke' ? 'Revoke staff access' : 'Change staff membership'}
        description={dialog?.mode === 'grant'
          ? 'The account must already exist with a confirmed email. The new member must enrol MFA before entering.'
          : `${dialog?.row?.username || dialog?.row?.user_id}. Revision ${dialog?.row?.revision}.`}
        fields={fields}
        submitLabel={dialog?.mode === 'grant' ? 'Grant access' : dialog?.mode === 'revoke' ? 'Revoke' : 'Save changes'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

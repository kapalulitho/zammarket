import {useState} from 'react';
import {
  ActionDialog, Badge, DataTable, ErrorState, Loading, Notice, Pager,
  Panel, SectionHeader, Toolbar,
} from './ControlUi';
import {REASON_FIELD} from './fields';
import {formatDate, statusTone} from '../../lib/adminApi';
import {useAdminAction, useAdminSection, useSupportThread} from '../../lib/useAdminData';

export default function SupportSection({capabilities, supportEnabled}) {
  const section = useAdminSection('support');
  const [selected, setSelected] = useState(null);
  const thread = useSupportThread(selected);
  const action = useAdminAction(() => { section.reload(); thread.reload(); });
  const [dialog, setDialog] = useState(null);
  const [excerpt, setExcerpt] = useState('');
  const canReply = capabilities.includes('support.reply');
  const canExcerpt = capabilities.includes('support.excerpt.read');

  const columns = [
    {key: 'subject', label: 'Ticket', render: row => (
      <div className="cc-entity"><strong>{row.subject}</strong><small>{row.category} · {row.id}</small></div>
    )},
    {key: 'requester', label: 'Requester', render: row => row.requester_masked || '—'},
    {key: 'state', label: 'State', render: row => <Badge tone={statusTone(row.state)}>{row.state}</Badge>},
    {key: 'priority', label: 'Priority', render: row => <Badge tone={row.priority === 'high' ? 'danger' : row.priority === 'low' ? 'muted' : 'warn'}>{row.priority}</Badge>},
    {key: 'created_at', label: 'Opened', render: row => formatDate(row.created_at)},
    {key: 'open', label: '', render: row => (
      <button type="button" className="cc-secondary" onClick={() => { action.clear(); setExcerpt(''); setSelected(row.id); }}>Open</button>
    )},
  ];

  const fields = dialog?.mode === 'reply'
    ? [
        {name: 'visibility', label: 'Visibility', type: 'select', required: true, options: [
          {value: 'internal', label: 'Internal note'},
          {value: 'requester', label: 'Reply visible to requester'},
        ]},
        {name: 'body', label: 'Message', type: 'textarea', required: true, rows: 5, maxLength: 4000},
      ]
    : dialog?.mode === 'status'
      ? [
          {name: 'state', label: 'New state', type: 'select', required: true, options: [
            {value: 'open', label: 'Open'},
            {value: 'pending', label: 'Pending'},
            {value: 'resolved', label: 'Resolved'},
            {value: 'closed', label: 'Closed'},
          ]},
          REASON_FIELD,
        ]
      : dialog?.mode === 'assign'
        ? [
            {name: 'assignee_id', label: 'Assignee account UUID', placeholder: 'Leave blank to unassign'},
            REASON_FIELD,
          ]
        : [
            {name: 'conversation_id', label: 'Conversation UUID', required: true, placeholder: 'Conversation attached to this requester'},
            REASON_FIELD,
          ];

  async function submit(values) {
    if (dialog.mode === 'reply') {
      return action.run('support.reply', {
        ticket_id: selected, revision: Number(thread.ticket?.revision ?? 0),
        visibility: values.visibility, body: values.body,
      });
    }
    if (dialog.mode === 'status') {
      return action.run('support.status', {
        ticket_id: selected, revision: Number(thread.ticket?.revision ?? 0),
        state: values.state, reason: values.reason,
      });
    }
    if (dialog.mode === 'assign') {
      return action.run('support.assign', {
        ticket_id: selected, assignee_id: values.assignee_id || '', reason: values.reason,
      });
    }
    const result = await action.run('support.excerpt', {
      ticket_id: selected, conversation_id: values.conversation_id.trim(), reason: values.reason,
    });
    if (result?.excerpt) setExcerpt(result.excerpt);
    return result;
  }

  return (
    <div>
      <SectionHeader title="Support inbox" description="Case-scoped support only. There is no general access to private messages: an excerpt requires an attached ticket, a reason and is audited." />
      {!supportEnabled && <Notice tone="danger">Support operations are disabled in Platform settings. Reads remain available; replies and excerpts are blocked.</Notice>}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      {excerpt && (
        <Panel title="Recorded excerpt" description="Stored with your reason. Treat it as sensitive case material." actions={<button type="button" className="cc-secondary" onClick={() => setExcerpt('')}>Close</button>}>
          <pre className="cc-excerpt">{excerpt}</pre>
        </Panel>
      )}

      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search subject, category or requester" />
        {section.phase === 'loading' && section.rows.length === 0 ? <Loading /> : section.phase === 'error' ? (
          <ErrorState message={section.error} onRetry={section.reload} />
        ) : (
          <>
            <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No support tickets match this search." />
            <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
          </>
        )}
      </Panel>

      {selected && (
        <Panel
          title={thread.ticket?.subject || 'Support thread'}
          description={thread.ticket ? `${thread.ticket.requester_masked || 'Requester'} · ${thread.ticket.category} · revision ${thread.ticket.revision}` : ''}
          actions={(
            <div className="cc-row-actions">
              {canReply && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'reply'}); }}>Reply</button>}
              {canReply && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'status'}); }}>Status</button>}
              {canReply && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'assign'}); }}>Assign</button>}
              {canExcerpt && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'excerpt'}); }}>Excerpt</button>}
              <button type="button" className="cc-secondary" onClick={() => setSelected(null)}>Close</button>
            </div>
          )}
        >
          {thread.phase === 'loading' && <Loading />}
          {thread.phase === 'error' && <ErrorState message={thread.error} onRetry={thread.reload} />}
          {thread.phase === 'ready' && (
            <div className="cc-thread">
              {thread.events.length === 0 && <p className="cc-muted">No replies or notes yet.</p>}
              {thread.events.map(event => (
                <article key={event.id} className={event.visibility === 'internal' ? 'is-internal' : ''}>
                  <header>
                    <Badge tone={event.visibility === 'internal' ? 'warn' : 'ok'}>{event.visibility === 'internal' ? 'Internal note' : 'Requester reply'}</Badge>
                    <time dateTime={event.created_at}>{formatDate(event.created_at)}</time>
                  </header>
                  <p>{event.body}</p>
                </article>
              ))}
            </div>
          )}
        </Panel>
      )}

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'reply' ? 'Add support message'
          : dialog?.mode === 'status' ? 'Change ticket status'
            : dialog?.mode === 'assign' ? 'Assign ticket' : 'Record case excerpt'}
        description={dialog?.mode === 'excerpt'
          ? 'The conversation must belong to the ticket requester. Only the 20 most recent messages are recorded.'
          : 'Staging records messages; no email or push delivery is performed by this build.'}
        fields={fields}
        submitLabel={dialog?.mode === 'excerpt' ? 'Read and record excerpt' : 'Save'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

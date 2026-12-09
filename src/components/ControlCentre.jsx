import {useCallback, useEffect, useRef, useState} from 'react';
import {supabase,backendMode} from '../supabase';
import '../control-centre.css';
import {
  CONTROL_ENVIRONMENT,
  controlAccess,
  controlErrorMessage,
  phaseLabel,
  isSectionImplemented,
  visibleSections,
} from '../lib/controlCentre';
import {
  challengeTotp,
  enrolTotp,
  loadMfaState,
  mfaErrorMessage,
  refreshAuthSession,
  unenrollTotp,
  verifyTotp,
} from '../lib/adminMfa';
import {useShellFlags} from '../lib/useAdminData';
import OverviewSection from './control/OverviewSection';
import {UsersSection, BusinessesSection, StaffSection} from './control/PeopleSections';
import {ListingsSection, CategoriesSection, ReportsSection} from './control/MarketplaceSections';
import SupportSection from './control/SupportSection';
import {PromotionsSection, FinanceSection, SubscriptionsSection} from './control/GrowthSections';
import {SettingsSection, AuditSection} from './control/SystemSections';

function ControlBrand() {
  return (
    <div className="control-brand">
      <img className="control-mark" src="/brand-mark.svg?v=2" width="38" height="38" alt="" />
      <div>
        <strong>ZamNexus</strong>
        <span>Control Centre</span>
      </div>
    </div>
  );
}

function Gate({ title, children, onExit }) {
  return (
    <div className="control-shell control-gate">
      <header className="control-gate-header">
        <ControlBrand />
        <span className="control-env">{CONTROL_ENVIRONMENT.toUpperCase()} ONLY</span>
      </header>
      <main className="control-gate-main">
        <span className="eyebrow">PRIVATE ADMINISTRATION</span>
        <h1>{title}</h1>
        {children}
        {onExit && <button type="button" className="control-link" onClick={onExit}>← Return to ZamNexus</button>}
      </main>
      <footer className="control-foot">
        Server-side authorisation · No public link · Sessions audited
      </footer>
    </div>
  );
}

function MfaGate({ state, enrolment, busy, error, notice, onStart, onDiscard, onSubmit, onRetry, onContinue }) {
  if (state.phase === 'loading') {
    return <p className="control-status" role="status"><span className="control-spinner" /> Reading your MFA state…</p>;
  }
  if (state.phase === 'error') {
    return (
      <>
        <p role="alert" className="control-error">{state.message}</p>
        <button type="button" className="control-primary" onClick={onRetry}>Try again</button>
      </>
    );
  }

  const verifiedFactor = state.factors?.verified?.[0] ?? null;
  const unverifiedFactor = state.factors?.unverified?.[0] ?? null;

  if (enrolment) {
    return (
      <div className="control-mfa">
        <h2>Set up your authenticator</h2>
        <p>Scan the QR code with an authenticator app, then enter the six-digit code it shows. The secret is shown once in this session.</p>
        <div className="control-qr">
          <img src={enrolment.qrCode} alt="Authenticator setup QR code" width="196" height="196" />
          <div>
            <span className="control-label">Manual secret</span>
            <code>{enrolment.secret}</code>
            <p className="control-muted">Keep this secret private. If the QR image does not appear, enter this secret manually in your authenticator app.</p>
          </div>
        </div>
        {error && <p role="alert" className="control-error">{error}</p>}
        {notice && <p role="status" className="control-muted">{notice}</p>}
        <form className="control-form" onSubmit={onSubmit}>
          <label>
            Six-digit code
            <input
              name="code"
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              pattern="[0-9]{6}"
              minLength={6}
              maxLength={6}
              required
              placeholder="000000"
            />
          </label>
          <button className="control-primary" disabled={busy}>{busy ? 'Verifying…' : 'Verify and continue'}</button>
        </form>
        <button type="button" className="control-link" disabled={busy} onClick={onDiscard}>
          Discard this incomplete setup
        </button>
      </div>
    );
  }

  if (state.phase === 'satisfied') {
    return (
      <>
        <p className="control-status" role="status">MFA is verified. Refresh access to continue.</p>
        <button type="button" className="control-primary" onClick={onContinue}>Continue</button>
      </>
    );
  }

  if (state.phase === 'verify' && verifiedFactor) {
    return (
      <div className="control-mfa">
        <h2>Enter your authenticator code</h2>
        <p>Your account is protected by an authenticator app. Enter the current six-digit code to reach the Control Centre.</p>
        {error && <p role="alert" className="control-error">{error}</p>}
        {notice && <p role="status" className="control-muted">{notice}</p>}
        <form className="control-form" onSubmit={onSubmit}>
          <label>
            Six-digit code
            <input
              name="code"
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              pattern="[0-9]{6}"
              minLength={6}
              maxLength={6}
              required
              autoFocus
              placeholder="000000"
            />
          </label>
          <button className="control-primary" disabled={busy}>{busy ? 'Verifying…' : 'Verify'}</button>
        </form>
      </div>
    );
  }

  return (
    <div className="control-mfa">
      <p>No verified authenticator is attached to this account yet. MFA is mandatory for every administrative role.</p>
      {unverifiedFactor && (
        <p className="control-muted">An earlier setup was not completed. Discard it and start again.</p>
      )}
      {error && <p role="alert" className="control-error">{error}</p>}
      <div className="control-actions">
        <button type="button" className="control-primary" disabled={busy} onClick={onStart}>
          {busy ? 'Starting…' : 'Set up authenticator'}
        </button>
        {unverifiedFactor && (
          <button type="button" className="control-link" disabled={busy} onClick={onDiscard}>
            Discard incomplete setup
          </button>
        )}
      </div>
    </div>
  );
}

function SectionRouter({active, access, flags, onNavigate}) {
  const capabilities = access.capabilities;
  const role = access.role;
  switch (active?.id) {
    case 'users':
      return <UsersSection capabilities={capabilities} />;
    case 'businesses':
      return <BusinessesSection capabilities={capabilities} sessionRole={role} />;
    case 'staff':
      return <StaffSection capabilities={capabilities} sessionRole={role} />;
    case 'listings':
      return <ListingsSection capabilities={capabilities} enforcementEnabled={flags?.enforcement_enabled === true} />;
    case 'categories':
      return <CategoriesSection capabilities={capabilities} />;
    case 'reports':
      return <ReportsSection capabilities={capabilities} />;
    case 'support':
      return <SupportSection capabilities={capabilities} supportEnabled={flags?.support_enabled !== false} />;
    case 'promotions':
      return <PromotionsSection capabilities={capabilities} promotionsEnabled={flags?.promotions_enabled !== false} />;
    case 'finance':
      return <FinanceSection capabilities={capabilities} financeEnabled={flags?.finance_enabled === true} />;
    case 'subscriptions':
      return <SubscriptionsSection capabilities={capabilities} financeEnabled={flags?.finance_enabled === true} />;
    case 'settings':
      return <SettingsSection capabilities={capabilities} sessionRole={role} />;
    case 'audit':
      return <AuditSection capabilities={capabilities} />;
    default:
      return <OverviewSection onNavigate={onNavigate} capabilities={capabilities} />;
  }
}

export default function ControlCentre({ user, onExit, onSignIn }) {
  const [access, setAccess] = useState({ phase: 'loading' });
  const [revision, setRevision] = useState(0);
  const [section, setSection] = useState('overview');
  const [notice, setNotice] = useState('');
  const [mfaState, setMfaState] = useState({ phase: 'loading' });
  const [enrolment, setEnrolment] = useState(null);
  const [mfaError, setMfaError] = useState('');
  const [mfaNotice, setMfaNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const requestRef = useRef(0);
  const flags = useShellFlags(access.phase === 'authorized');

  // Keep the private surface out of search indexes as defence in depth. The
  // server remains the security boundary.
  useEffect(() => {
    const previousTitle = document.title;
    document.title = 'Control Centre · ZamNexus';
    const meta = document.createElement('meta');
    meta.name = 'robots';
    meta.content = 'noindex, nofollow, noarchive';
    document.head.appendChild(meta);
    return () => {
      document.title = previousTitle;
      meta.remove();
    };
  }, []);

  const loadAccess = useCallback(async () => {
    const request = ++requestRef.current;
    try {
      const { data, error } = await supabase.rpc('admin_session');
      if (error) throw error;
      if (request === requestRef.current) setAccess(controlAccess(data));
    } catch (failure) {
      if (request === requestRef.current) {
        setAccess({ phase: 'error', message: controlErrorMessage(failure) });
      }
    }
  }, []);

  useEffect(() => {
    if (backendMode !== 'staging' || !user) return undefined;
    // Async server read: the only synchronous work is starting the request.
    // oxlint-disable-next-line react/set-state-in-effect
    loadAccess();
    return () => { requestRef.current += 1; };
  }, [loadAccess, revision, user]);

  useEffect(() => {
    if (access.phase !== 'mfa_required') return undefined;
    let active = true;
    loadMfaState(supabase.auth)
      .then(next => { if (active) setMfaState(next); })
      .catch(failure => {
        if (active) setMfaState({ phase: 'error', message: mfaErrorMessage(failure, 'Could not read your MFA state.') });
      });
    return () => { active = false; };
  }, [access.phase, revision]);

  function refresh() {
    setAccess({ phase: 'loading' });
    setNotice('');
    setMfaError('');
    setMfaNotice('');
    setRevision(value => value + 1);
  }

  async function startEnrolment() {
    if (busy) return;
    setBusy(true);
    setMfaError('');
    setMfaNotice('');
    try {
      const next = await enrolTotp(supabase.auth);
      setEnrolment(next);
      setMfaState(previous => ({ ...previous, phase: 'enrol_pending' }));
    } catch (failure) {
      setMfaError(mfaErrorMessage(failure, 'Authenticator setup could not be started.'));
    } finally {
      setBusy(false);
    }
  }

  async function discardEnrolment() {
    if (busy) return;
    const factorId = enrolment?.factorId ?? mfaState.factors?.unverified?.[0]?.id;
    setBusy(true);
    setMfaError('');
    setMfaNotice('');
    try {
      if (factorId) await unenrollTotp(supabase.auth, factorId);
      setEnrolment(null);
      setMfaState({ phase: 'loading' });
      setRevision(value => value + 1);
    } catch (failure) {
      setMfaError(mfaErrorMessage(failure, 'The incomplete setup could not be discarded.'));
    } finally {
      setBusy(false);
    }
  }

  async function submitMfaCode(event) {
    event.preventDefault();
    if (busy) return;
    const code = new FormData(event.currentTarget).get('code');
    const factorId = enrolment?.factorId ?? mfaState.factors?.verified?.[0]?.id ?? mfaState.factors?.unverified?.[0]?.id;
    if (!factorId) {
      setMfaError('Start authenticator setup again.');
      return;
    }
    setBusy(true);
    setMfaError('');
    setMfaNotice('');
    try {
      const challengeId = await challengeTotp(supabase.auth, factorId);
      await verifyTotp(supabase.auth, factorId, challengeId, code);
      await refreshAuthSession(supabase.auth);
      setEnrolment(null);
      setMfaNotice('MFA verified. Loading the Control Centre…');
      setRevision(value => value + 1);
    } catch (failure) {
      setMfaError(mfaErrorMessage(failure, 'That code could not be verified. Try the newest code.'));
    } finally {
      setBusy(false);
    }
  }

  if (backendMode !== 'staging') {
    return (
      <Gate title="Control Centre is not enabled here." onExit={onExit}>
        <p>Administrative access is disabled on this connection. The Control Centre is staging-only at this stage of the programme.</p>
      </Gate>
    );
  }

  if (!user || access.phase === 'signed_out') {
    return (
      <Gate title="Sign in to continue." onExit={onExit}>
        <p>A verified staff account is required. Sign in, then return to <code>/control</code>.</p>
        {onSignIn && <button type="button" className="control-primary" onClick={onSignIn}>Go to sign in</button>}
      </Gate>
    );
  }

  if (access.phase === 'loading') {
    return (
      <Gate title="Checking access…">
        <p className="control-status" role="status"><span className="control-spinner" /> Asking the server whether this account may enter…</p>
      </Gate>
    );
  }

  if (access.phase === 'error') {
    return (
      <Gate title="The Control Centre could not be opened." onExit={onExit}>
        <p role="alert" className="control-error">{access.message}</p>
        <div className="control-actions">
          <button type="button" className="control-primary" onClick={refresh}>Try again</button>
        </div>
      </Gate>
    );
  }

  if (access.phase === 'mfa_required') {
    return (
      <Gate title="Verify it’s you." onExit={onExit}>
        <p className="control-muted">
          Signed in as <strong>{access.roleLabel}</strong>. Administrative access requires a verified authenticator at assurance level 2.
        </p>
        <MfaGate
          state={mfaState}
          enrolment={enrolment}
          busy={busy}
          error={mfaError}
          notice={mfaNotice}
          onStart={startEnrolment}
          onDiscard={discardEnrolment}
          onSubmit={submitMfaCode}
          onRetry={refresh}
          onContinue={refresh}
        />
      </Gate>
    );
  }

  if (access.phase !== 'authorized') {
    return (
      <Gate title="Control Centre is not available for this account." onExit={onExit}>
        <p>This account does not hold an enabled administrative membership. Access is granted only by the owner through a server-side role.</p>
      </Gate>
    );
  }

  const groups = visibleSections(access.capabilities);
  const items = groups.flatMap(group => group.items);
  const active = items.find(item => item.id === section) ?? items[0] ?? null;

  return (
    <div className="control-shell">
      <aside className="control-sidebar">
        <ControlBrand />
        <span className="control-env">{CONTROL_ENVIRONMENT.toUpperCase()} ONLY</span>
        <nav className="control-nav" aria-label="Control Centre sections">
          {groups.map(group => (
            <div className="control-nav-group" key={group.group}>
              <span className="control-nav-label">{group.group}</span>
              {group.items.map(item => (
                <button
                  key={item.id}
                  type="button"
                  className={active?.id === item.id ? 'is-active' : undefined}
                  aria-current={active?.id === item.id ? 'page' : undefined}
                  onClick={() => { setSection(item.id); setNotice(''); }}
                >
                  <span>{item.label}</span>
                  {!isSectionImplemented(item) && <small>{phaseLabel(item.phase)}</small>}
                </button>
              ))}
            </div>
          ))}
        </nav>
        <div className="control-sidebar-foot">
          <span className="control-label">Signed in as</span>
          <strong>{access.roleLabel}</strong>
          <span className="control-mfa-badge">MFA · AAL2</span>
        </div>
      </aside>

      <div className="control-main">
        <header className="control-topbar">
          <span className="control-crumb">Control Centre / {active?.label ?? 'Overview'}</span>
          <div className="control-topbar-actions">
            <span className="control-env control-env-inline">{CONTROL_ENVIRONMENT.toUpperCase()}</span>
            <button type="button" className="control-link" onClick={() => setSection('overview')}>Overview</button>
            <button type="button" className="control-link" onClick={refresh}>Refresh access</button>
            <button type="button" className="control-link" onClick={onExit}>Exit to ZamNexus</button>
          </div>
        </header>

        <main className="control-content">
          {notice && <p role="status" className="control-notice">{notice} <button type="button" className="control-link" onClick={() => setNotice('')}>Dismiss</button></p>}
          <SectionRouter
            active={active}
            access={access}
            flags={flags}
            onNavigate={id => { setSection(id); setNotice(''); }}
          />
        </main>
      </div>
    </div>
  );
}

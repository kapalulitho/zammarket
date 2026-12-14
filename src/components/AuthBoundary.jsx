import { useEffect, useRef, useState } from 'react';
import { supabase, registrationRequiresEmailConfirmation, backendMode } from '../supabase';
import { Brand, Welcome } from './Design';
import { WelcomeLive } from './HomeDiscovery';
import ProfileGate from './ProfileGate';
import ThemeControl from './ThemeControl';
import AuthPrompt from './AuthPrompt';
import {verifyEmailCode,resendEmailCode,otpErrorMessage,otpResendSeconds} from '../lib/emailOtp';
import {controlCentreBypassesProfile} from '../lib/controlCentre';
import { createAuthSession } from '../lib/authSession';
import { navigate, publicPath, authPath, browsePath, detailFromPath, usePath, pagePaths } from '../lib/routes';
import { saveIntent, returnPath, nextParam, clearIntent } from '../lib/authIntent';

const reasonFor = (action, label) => {
  if (label) return label;
  switch (action) {
    case 'save': return 'save this listing';
    case 'message': return 'message this seller';
    case 'publish': return 'publish a listing';
    case 'cart': return 'add items to your cart';
    case 'apply': return 'apply for this role';
    case 'enquire': return 'send an enquiry';
    case 'manage': return 'manage your listings';
    case 'profile': return 'open your profile';
    case 'business': return 'open your business workspace';
    default: return 'message sellers, save listings or publish your own advertisements';
  }
};

function AuthForm({mode,next=''}) {
  const [step,setStep] = useState('email');
  const [useCode,setUseCode] = useState(false);
  const [email,setEmail] = useState('');
  const [busy,setBusy] = useState(false);
  const [error,setError] = useState('');
  const [notice,setNotice] = useState('');
  const [codeRound,setCodeRound] = useState(0);
  const [resendAt,setResendAt] = useState(0);
  const [clock,setClock] = useState(Date.now);
  const resendWait=otpResendSeconds(resendAt,clock);
  const nextQuery = next ? `?next=${encodeURIComponent(next)}` : '';
  function markCodeRequested(){const now=Date.now();setClock(now);setResendAt(now+60000);}
  useEffect(()=>{if(step!=='code'||!resendAt)return;const timer=setInterval(()=>{const now=Date.now();setClock(now);if(now>=resendAt)clearInterval(timer);},1000);return()=>clearInterval(timer);},[step,resendAt]);
  async function submit(event) {
    event.preventDefault();
    if (busy) return;
    const form = Object.fromEntries(new FormData(event.currentTarget));
    setBusy(true); setError(''); setNotice('');
    try {
      if (step === 'email') {
        const address = String(form.email).trim();
        if(mode === 'signup') {
          if(!await registrationRequiresEmailConfirmation())throw new Error('Registration configuration unavailable');
          if(form.password !== form.confirm_password) throw new Error('Passwords do not match.');
          const {data,error:failure}=await supabase.auth.signUp({email:address,password:String(form.password)});
          if(failure)throw failure;
          if(data?.session){await supabase.auth.signOut({scope:'local'});throw new Error('Registration configuration unavailable');}
          // Enumeration-safe duplicate signal: an existing account comes back with no linked identities.
          if(data?.user&&Array.isArray(data.user.identities)&&data.user.identities.length===0)throw new Error('user_already_exists');
          setEmail(address);setStep('code');markCodeRequested();
        } else if(useCode) {
          const {error:failure}=await supabase.auth.signInWithOtp({email:address,options:{shouldCreateUser:false}});if(failure)throw failure;setEmail(address);setStep('code');markCodeRequested();
        } else {
          const {error:failure}=await supabase.auth.signInWithPassword({email:address,password:String(form.password)});
          if(failure?.code === 'email_not_confirmed'){setEmail(address);setStep('code');return;}
          if(failure)throw failure;
        }
      } else {
        await verifyEmailCode(supabase.auth,email,form.code,!useCode);
        // The Auth subscription returns the person to the page they came from.
      }
    } catch (failure) {
      // One account per email: surface it plainly whether Supabase reports it as an
      // error code, an "already registered" message, or the enumeration-safe fake success.
      const duplicate=failure.code==='user_already_exists'||failure.message==='user_already_exists'||/already (registered|exists)/i.test(failure.message||'');
      setError(duplicate ? 'One account per email. This email already has an account — sign in instead, or use a different email.' : failure.message === 'Registration configuration unavailable' ? 'Registration is not available right now. Please try again later.' : failure.message === 'Passwords do not match.' ? failure.message : step === 'email' ? mode === 'signup' ? 'Unable to register. Check your details and password requirements, then retry.' : 'Sign-in failed. Check your email/password and verify your email first.' : otpErrorMessage(failure));
    }
    finally {setBusy(false);}
  }
  return <section className="form-page auth-page">
    <span className="eyebrow">YOUR LOCAL MARKETPLACE</span>
    <h1>{step === 'code' ? 'Check your inbox.' : mode === 'signup' ? 'Your next chapter starts local.' : 'Good to see you again.'}</h1>
    <p className="muted">{step === 'code' ? (backendMode === 'staging' ? `Confirm ${email} using the link in your newest email, or enter its six-digit code if one is included.` : `Enter the six-digit code from the newest email we sent to ${email}. Can't find it? Check spam, then use Resend below.`) : mode === 'signup' ? 'Create your ZamNexus account and make room for new possibilities.' : 'Sign in to your ZamNexus account. Your local marketplace is waiting.'}</p>
    {next&&<p className="auth-return-note">You’ll return to the page you were on as soon as you’re signed in.</p>}
    {step==='code'&&backendMode==='staging'&&<details className="setup-notice"><summary>Received a confirmation link instead of a code?</summary><p>This staging environment still needs its email template configured for codes. You can confirm with the link from your latest email, then sign in here with the same email and password. Avoid creating the account again. Email verification is still required.</p><button type="button" className="text-button" onClick={()=>navigate('/signin'+nextQuery)}>Already confirmed? Go to Sign In</button></details>}
    {error && <p role="alert" className="auth-error">{error}</p>}
    {notice && <p role="status" className="muted">{notice}</p>}
    <form key={`${step}-${codeRound}`} onSubmit={submit}>
      {step === 'email' ? <label>Email<input required type="email" name="email" autoComplete="email" maxLength={254} defaultValue={email}/></label> :
        <label>Code from email<input required name="code" type="text" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" minLength={6} maxLength={6} placeholder="Six-digit code" title="Enter the six-digit verification code"/></label>}
      {step === 'email' && !useCode && <><label>Password<input required type="password" name="password" minLength={mode === 'signup' ? 8 : 1} maxLength={128} autoComplete={mode === 'signup' ? 'new-password' : 'current-password'}/></label>
        {mode === 'signup' && <><label>Confirm password<input required type="password" name="confirm_password" minLength={8} maxLength={128} autoComplete="new-password"/></label><p className="muted">At least 8 characters. We’ll send an email verification code next.</p></>}</>}
      <button className="primary-button" disabled={busy}>{busy ? 'Please wait...' : step === 'email' ? mode === 'signup' ? 'Create account & send code' : useCode ? 'Send sign-in code' : 'Sign In' : useCode ? 'Verify and sign in' : 'Verify email'}</button>
    </form>
    {step === 'code' ? <p><button className="text-button" disabled={busy||resendWait>0} onClick={async () => {if(busy||otpResendSeconds(resendAt)>0)return;setBusy(true);setError('');setNotice('');try{await resendEmailCode(supabase.auth,email,!useCode);markCodeRequested();setCodeRound(value=>value+1);setNotice('A new verification code was requested. Check your inbox and spam folder, then use the newest code.');}catch(failure){setError(otpErrorMessage(failure,'resend'));}finally{setBusy(false);}}}>{resendWait>0?`Resend available in ${resendWait}s`:'Resend verification code'}</button></p> :
      <p className="auth-switch">{mode === 'signup' ? 'Already part of the community?' : 'New around here?'} <button disabled={busy} className="text-button" onClick={() => navigate((mode === 'signup' ? '/signin' : '/create-account')+nextQuery)}>{mode === 'signup' ? 'Sign In' : 'Create Account'}</button></p>}
    {mode === 'signin' && step === 'email' && <p><button className="text-button" disabled={busy} onClick={()=>setUseCode(value=>!value)}>{useCode?'Use email & password':'Previously used email codes, or forgot your password?'}</button></p>}
    <button className="back-button" onClick={() => navigate('/')}>← Back to welcome</button>
  </section>;
}

export default function AuthBoundary({component: Content}) {
  const [year] = useState(() => new Date().getFullYear());
  const [state,setState] = useState({status:'loading',user:null,error:''});
  const [logoutBusy,setLogoutBusy] = useState(false);
  const [logoutError,setLogoutError] = useState('');
  const [prompt,setPrompt] = useState(null);
  const controller = useRef(null);
  const path = usePath();
  const next = nextParam(window.location.search);

  useEffect(() => {
    const session = createAuthSession(supabase.auth,next => {
      if (next.status === 'anonymous' && next.reason === 'signout') navigate('/',true);
      else if (next.status === 'anonymous' && !publicPath(window.location.pathname)) {
        const here = window.location.pathname + window.location.search;
        navigate('/signin?next='+encodeURIComponent(here),true);
      }
      if (next.status === 'authenticated' && (next.reason === 'signin' || authPath(window.location.pathname))) navigate(returnPath('/home'),true);
      if (next.status !== 'authenticated') setLogoutError('');
      setState(next);
    });
    controller.current = session;
    return () => {session.stop(); controller.current = null;};
  },[]);
  useEffect(() => {
    if (state.status === 'anonymous' && !publicPath(path)) {
      const here = window.location.pathname + window.location.search;
      navigate('/signin?next='+encodeURIComponent(here),true);
    }
    if (state.status === 'authenticated' && authPath(path)) navigate(returnPath('/home'),true);
  },[state.status,path]);

  function requestAccount(intent) {
    const record = intent && typeof intent === 'object' && !intent.nativeEvent ? intent : {};
    // Where the person actually is right now is the most accurate return point:
    // a product detail URL, a filtered search, or a category page.
    const here = typeof window !== 'undefined' ? window.location.pathname + window.location.search : '/home';
    const destination = record.path || here || (record.page && pagePaths[record.page]) || '/home';
    saveIntent({
      action: record.action || 'continue',
      label: record.label || '',
      listingId: record.listingId,
      page: record.page,
      path: destination,
    });
    setPrompt({
      reason: reasonFor(record.action, record.label),
      path: destination,
    });
  }
  function dismissPrompt() {
    // Choosing "Continue Browsing" abandons the pending action on purpose.
    clearIntent();
    setPrompt(null);
  }
  function goAuth(target) {
    const here = prompt?.path || (window.location.pathname + window.location.search);
    setPrompt(null);
    navigate(`${target}?next=${encodeURIComponent(here)}`);
  }

  async function logout() {
    if (logoutBusy) return;
    setLogoutBusy(true); setLogoutError('');
    try {await controller.current.signOut();}
    catch {setLogoutError('Unable to sign out. Check your connection and try again.');}
    finally {setLogoutBusy(false);}
  }
  if (state.status === 'authenticated') {
    const directControl = controlCentreBypassesProfile(path, state.user);
    return <>{logoutError && <p className="app-notice" role="alert">{logoutError}</p>}{directControl
      ? <Content user={state.user} profile={null} onProfileSaved={() => {}} onLogout={logout} logoutBusy={logoutBusy}/>
      : <ProfileGate key={state.user.id} user={state.user} component={Content} onLogout={logout} logoutBusy={logoutBusy}/>}</>;
  }
  if (state.status === 'anonymous' && (browsePath(path) || detailFromPath(path))) return <>
    <Content user={null} profile={null} onLogin={requestAccount}/>
    <AuthPrompt open={!!prompt} reason={prompt?.reason} onSignIn={()=>goAuth('/signin')} onCreateAccount={()=>goAuth('/create-account')} onClose={dismissPrompt}/>
  </>;
  return <div className="guest-shell">
    <header className="guest-header"><button className="brand" onClick={() => navigate('/')} aria-label="ZamNexus welcome"><Brand/></button><ThemeControl/></header>
    <main className="guest-main">
      {state.status === 'loading' ? <section className="session-screen" role="status"><img src="/brand-mark.svg" width="64" height="64" alt=""/><span className="session-spinner"/><p>Getting your ZamNexus ready...</p></section> :
        state.status === 'error' ? <section className="form-page centered-page"><h1>Let’s reconnect.</h1><p role="alert">{state.error}</p><button className="primary-button" onClick={() => controller.current.retry()}>Try again</button></section> :
          path === '/signin' || path === '/create-account' ? <AuthForm key={path} mode={path === '/create-account' ? 'signup' : 'signin'} next={next}/> :
            <Welcome onNavigate={navigate} onBrowse={()=>navigate('/home')} onAccount={() => navigate('/create-account')} onSignIn={() => navigate('/signin')}><WelcomeLive onNavigate={navigate}/></Welcome>}
    </main>
    <footer className="guest-footer">
      <div className="guest-footer-links">
        <button type="button" onClick={()=>navigate('/explore')}>Explore</button>
        <button type="button" onClick={()=>navigate('/shops')}>Shops</button>
        <button type="button" onClick={()=>navigate('/safety')}>Safety</button>
      </div>
      <div className="guest-footer-meta"><span>© {year} ZamNexus</span><span>Shop Local, Sell Easy.</span></div>
    </footer>
  </div>;
}

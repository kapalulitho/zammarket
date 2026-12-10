import {useCallback, useEffect, useRef, useState} from 'react';
import {adminCommand, adminQuery, adminSupportThread, friendlyAdminError, PAGE_SIZE} from './adminApi';

export function useAdminSection(section) {
  const [state, setState] = useState({phase: 'loading', rows: [], total: 0, error: ''});
  const [draft, setDraft] = useState('');
  const [applied, setApplied] = useState('');
  const [offset, setOffset] = useState(0);
  const [reloadKey, setReloadKey] = useState(0);
  const requestRef = useRef(0);
  const sectionRef = useRef(section);

  useEffect(() => {
    const request = ++requestRef.current;
    const sectionChanged = sectionRef.current !== section;
    sectionRef.current = section;
    // oxlint-disable-next-line react/set-state-in-effect
    setState(current => sectionChanged
      ? {phase: 'loading', rows: [], total: 0, error: ''}
      : {...current, phase: 'loading', error: ''});
    adminQuery(section, {search: applied, limit: PAGE_SIZE, offset})
      .then(result => {
        if (request === requestRef.current) {
          setState({phase: 'ready', rows: result.rows, total: result.total, error: ''});
        }
      })
      .catch(error => {
        if (request === requestRef.current) {
          setState(current => ({...current, phase: 'error', error: friendlyAdminError(error)}));
        }
      });
    return () => { requestRef.current += 1; };
  }, [section, applied, offset, reloadKey]);

  const applySearch = useCallback(() => {
    setOffset(0);
    setApplied(draft.trim());
  }, [draft]);

  const reload = useCallback(() => setReloadKey(value => value + 1), []);

  const goTo = useCallback(next => setOffset(Math.max(0, next)), []);

  return {
    ...state,
    draft,
    setDraft,
    applySearch,
    reload,
    offset,
    goTo,
    limit: PAGE_SIZE,
  };
}

export function useAdminAction(onSuccess) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const run = useCallback(async (action, payload) => {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const result = await adminCommand(action, payload);
      setNotice('Saved. The audit log has been updated.');
      onSuccess?.(result);
      return result;
    } catch (failure) {
      setError(friendlyAdminError(failure));
      return null;
    } finally {
      setBusy(false);
    }
  }, [onSuccess]);

  const clear = useCallback(() => { setError(''); setNotice(''); }, []);

  return {busy, error, notice, run, clear};
}

// Reads the overview flags (enforcement/finance/support) for shell-wide notices.
// Only runs after the server has authorised the session.
export function useShellFlags(enabled) {
  const [flags, setFlags] = useState(null);

  useEffect(() => {
    if (!enabled) {
      // oxlint-disable-next-line react/set-state-in-effect
      setFlags(null);
      return undefined;
    }
    let active = true;
    adminQuery('overview')
      .then(result => { if (active) setFlags(result.rows[0] ?? {}); })
      .catch(() => { if (active) setFlags({}); });
    return () => { active = false; };
  }, [enabled]);

  return flags;
}

// Loads one support thread and keeps the selection in sync.
export function useSupportThread(ticketId) {
  const [state, setState] = useState({phase: 'idle', ticket: null, events: [], error: ''});
  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => {
    if (!ticketId) {
      // oxlint-disable-next-line react/set-state-in-effect
      setState({phase: 'idle', ticket: null, events: [], error: ''});
      return undefined;
    }
    let active = true;
    // oxlint-disable-next-line react/set-state-in-effect
    setState(current => ({...current, phase: 'loading', error: ''}));
    adminSupportThread(ticketId)
      .then(result => { if (active) setState({phase: 'ready', ...result, error: ''}); })
      .catch(error => {
        if (active) setState(current => ({...current, phase: 'error', error: friendlyAdminError(error)}));
      });
    return () => { active = false; };
    // oxlint-disable-next-line react/exhaustive-deps
  }, [ticketId, reloadKey]);

  return {...state, reload: () => setReloadKey(value => value + 1)};
}

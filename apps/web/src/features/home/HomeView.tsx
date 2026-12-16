import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { useI18n, type Language } from '../../lib/i18n';
import type { Membership } from '../../domain/auth';
import { membershipContextKey, toAppRole } from '../../domain/auth';
import { loadMemberships, loadProfile } from '../../data/auth';
import { Button, Card, StatePanel } from '../../components/ui';
import { groupProperties } from '../../domain/portfolio';
import { listManagedListings, type ListingRecord } from '../../data/marketplace';
import { listIncompleteOwnedProperties, type IncompleteProperty } from '../../data/portfolio';
import { AppShell, type AppDestination } from '../shell/AppShell';
import { PortfolioView } from '../properties/PortfolioView';
import { CreatePropertyView, creationDraftKey, readCreationDraft, type CreationDraft } from '../properties/CreatePropertyView';
import { PropertyHub, type HubSection } from '../properties/PropertyHub';
import { SettingsView } from '../settings/SettingsView';
import { TasksView } from '../tasks/TasksView';
import { Messages } from '../messages/Messages';
import { useMessageUnread } from '../messages/useMessageUnread';
import { NotificationCenter, type NotificationNavigation } from '../notifications/NotificationCenter';

export type HomeRoute = {
  destination: AppDestination;
  propertyId?: string;
  unitId?: string;
  tenancyId?: string;
  section?: HubSection;
};

export type HomeNavigationGuard = {
  hasDirtyForm: () => boolean;
  isCreationBusy: () => boolean;
  requestNavigation: (action: () => void, onCancel?: () => void) => void | boolean;
};

type Props = {
  session: Session;
  onSignedOut: () => void;
  onOpenGallery?: () => void;
  onOpenMarket?: () => void;
  onOpenLandlordMarket?: (scope?: { propertyId: string; unitId: string | null; overview?: boolean; layout?: 'whole_home' | 'multi_unit' | null; propertyName?: string }) => void;
  onOpenInvitation?: () => void;
  initialRoute?: HomeRoute | null;
  onRouteChange?: (hash: string) => void;
  onNavigationGuardChange?: (guard: HomeNavigationGuard | null) => void;
};

const HUB_SECTIONS: HubSection[] = ['overview', 'rental', 'photos', 'assets', 'private', 'maintenance', 'repairs', 'rules', 'invitations', 'sharing', 'messages', 'listings', 'settings'];

export function parseHomeHash(hash = window.location.hash): HomeRoute | null {
  if (!hash.startsWith('#/')) return null;
  const [path, query = ''] = hash.slice(1).split('?');
  const parts = path.split('/').filter(Boolean);
  const root = parts[0];
  if (!['properties', 'home', 'messages', 'tasks', 'settings'].includes(root)) return null;
  const params = new URLSearchParams(query);
  const section = params.get('section') as HubSection | null;
  return {
    destination: root === 'home' ? 'properties' : root as AppDestination,
    propertyId: params.get('property') ?? undefined,
    unitId: params.get('unit') ?? undefined,
    tenancyId: params.get('tenancy') ?? undefined,
    section: section && HUB_SECTIONS.includes(section) ? section : undefined,
  };
}

const TENANT_HUB_SECTIONS: ReadonlySet<HubSection> = new Set<HubSection>([
  'overview', 'rental', 'photos', 'maintenance', 'repairs', 'rules', 'messages',
]);

export function roleSafeHubSection(role: 'landlord' | 'tenant', section: HubSection | undefined): HubSection {
  if (!section) return 'overview';
  return role === 'tenant' && !TENANT_HUB_SECTIONS.has(section) ? 'overview' : section;
}

function routeMembership(route: HomeRoute | null | undefined, rows: Membership[]): Membership | undefined {
  if (!route) return undefined;
  const scoped = rows.filter(row =>
    (!route.unitId || row.unit_id === route.unitId)
    && (!route.propertyId || row.property_id === route.propertyId));
  if (route.tenancyId) {
    const exact = scoped.find(row => row.tenancy_id === route.tenancyId);
    if (exact) return exact;
    // Landlord memberships do not carry a tenant's historical tenancy ID.
    // Only an explicit unit-scoped message route may use that fallback.
    if (route.unitId && (route.destination === 'messages' || route.section === 'messages')) {
      return scoped.find(row => toAppRole(row.role) === 'landlord');
    }
    return undefined;
  }
  if (route.unitId || route.propertyId) return scoped[0];
  return undefined;
}

export function homeHash(route: HomeRoute): string {
  const params = new URLSearchParams();
  if (route.propertyId) params.set('property', route.propertyId);
  if (route.unitId) params.set('unit', route.unitId);
  if (route.tenancyId) params.set('tenancy', route.tenancyId);
  if (route.section && route.section !== 'overview') params.set('section', route.section);
  const query = params.toString();
  return `#/${route.destination === 'properties' ? 'properties' : route.destination}${query ? `?${query}` : ''}`;
}

export function HomeView({ session, onSignedOut, onOpenMarket, onOpenLandlordMarket, onOpenInvitation, initialRoute, onRouteChange, onNavigationGuardChange }: Props) {
  const { t, language } = useI18n();
  const user = session.user;
  const [memberships, setMemberships] = useState<Membership[]>([]);
  const [selectedIds, setSelectedIds] = useState<Record<'landlord' | 'tenant', string | null>>({ landlord: null, tenant: null });
  const [selectionCleared, setSelectionCleared] = useState<Record<'landlord' | 'tenant', boolean>>({ landlord: false, tenant: false });
  const [role, setRole] = useState<'landlord' | 'tenant'>('landlord');
  const [destination, setDestination] = useState<AppDestination>(initialRoute?.destination ?? 'properties');
  const [hubOpen, setHubOpen] = useState(Boolean(initialRoute?.unitId || initialRoute?.propertyId || initialRoute?.section));
  const [creating, setCreating] = useState(false);
  const [creationResume, setCreationResume] = useState<CreationDraft | null>(() => {
    const draft = readCreationDraft(user.id);
    return draft.propertyId ? draft : null;
  });
  const [serverIncompleteProperties, setServerIncompleteProperties] = useState<IncompleteProperty[]>([]);
  const [recoveryProperty, setRecoveryProperty] = useState<IncompleteProperty | null>(null);
  const [creationOpenKey, setCreationOpenKey] = useState(0);
  const [section, setSection] = useState<HubSection>(initialRoute?.section ?? 'overview');
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [displayName, setDisplayName] = useState('');
  const [preferredLanguage, setPreferredLanguage] = useState<Language>(language);
  const [listings, setListings] = useState<ListingRecord[]>([]);
  const [notificationSignal, setNotificationSignal] = useState(0);
  const [messageFocus, setMessageFocus] = useState<{ tenancyId: string; nonce: number } | null>(null);
  const [messageOverview, setMessageOverview] = useState(false);
  const [hubUnitId, setHubUnitId] = useState<string | null | undefined>(initialRoute?.unitId);
  const [maintenanceFocus, setMaintenanceFocus] = useState<{ requestId: string; nonce: number } | null>(null);
  const [hubRequest, setHubRequest] = useState<{ section: HubSection; nonce: number } | null>(null);
  const [historyTenancyId, setHistoryTenancyId] = useState<string | null>(null);
  const [dirtyForm, setDirtyForm] = useState<string | null>(null);
  const [partialPropertyCreation, setPartialPropertyCreation] = useState(false);
  const [pendingNavigation, setPendingNavigation] = useState<(() => void | boolean) | null>(null);
  const creationBusyRef = useRef(false);
  const dirtyFormRef = useRef<string | null>(null);
  const pendingNavigationRef = useRef<(() => void | boolean) | null>(null);
  const pendingCancelRef = useRef<(() => void) | null>(null);
  const dialogRef = useRef<HTMLDivElement>(null);
  const keepEditingRef = useRef<HTMLButtonElement>(null);
  const lastFormFocusRef = useRef<HTMLElement | null>(null);
  const loadGeneration = useRef(0);
  const recoveryGeneration = useRef(0);
  const portfolioScrollY = useRef(0);
  const previousDetailView = useRef(false);
  const initialRouteRef = useRef(initialRoute);
  const initialRoleResolved = useRef(false);
  const routeRef = useRef<HomeRoute | null>(null);
  const selectedContextKey = selectedIds[role] ?? '';
  const { summary: unread, conversations, applySummary: applyUnreadSummary } = useMessageUnread(user.id, selectedContextKey);
  const handleUnreadSummary = useCallback((next: Parameters<typeof applyUnreadSummary>[0]) => applyUnreadSummary(next), [applyUnreadSummary]);

  const landlordGroups = useMemo(() => groupProperties(memberships, 'landlord'), [memberships]);
  const tenantGroups = useMemo(() => groupProperties(memberships, 'tenant'), [memberships]);
  const groups = role === 'landlord' ? landlordGroups : tenantGroups;
  const roleRows = useMemo(() => memberships.filter(row => toAppRole(row.role) === role), [memberships, role]);
  const selected = selectionCleared[role]
    ? null
    : roleRows.find(row => membershipContextKey(row) === selectedIds[role]) ?? roleRows[0] ?? null;
  const propertyMemberships = selected ? roleRows.filter(row => row.property_id === selected.property_id) : [];
  const hubMembership = selected && role === 'landlord' && selected.unit_id !== null
    ? propertyMemberships.find(row => row.unit_id === null) ?? selected
    : selected;
  const activeHubUnitId = role === 'landlord'
    ? (hubUnitId !== undefined && selected?.property_id ? hubUnitId : selected?.unit_id ?? null)
    : selected?.unit_id ?? null;
  const hasLandlord = memberships.some(row => toAppRole(row.role) === 'landlord');
  const hasTenant = memberships.some(row => toAppRole(row.role) === 'tenant');
  const endedConversations = useMemo(() => conversations.filter(row => row.tenancy.status === 'ended' && row.viewer_role !== 'landlord'), [conversations]);
  const creationRecoveryRows = useMemo(() => {
    const byId = new Map(serverIncompleteProperties.map(property => [property.propertyId, property]));
    if (creationResume?.propertyId) {
      const server = byId.get(creationResume.propertyId);
      byId.set(creationResume.propertyId, {
        propertyId: creationResume.propertyId,
        name: creationResume.name || server?.name || '',
        propertyType: creationResume.propertyType ?? server?.propertyType ?? 'single_family',
        city: creationResume.city ?? server?.city ?? '',
        state: creationResume.state ?? server?.state ?? '',
        country: creationResume.country ?? server?.country ?? 'US',
        rentalIntent: creationResume.rentalIntent ?? server?.rentalIntent,
        layoutMode: creationResume.layoutMode ?? server?.layoutMode,
      });
    }
    return [...byId.values()];
  }, [creationResume, serverIncompleteProperties]);

  const setFormDirty = useCallback((form: string, dirty: boolean) => {
    if (!dirty && dirtyFormRef.current && dirtyFormRef.current !== form) return;
    const next = dirty ? form : null;
    dirtyFormRef.current = next;
    setDirtyForm(current => current === next ? current : next);
  }, []);
  const clearDirty = useCallback(() => {
    dirtyFormRef.current = null;
    setDirtyForm(null);
    setPartialPropertyCreation(false);
  }, []);
  const refreshCreationRecovery = useCallback(async () => {
    const generation = ++recoveryGeneration.current;
    const draft = readCreationDraft(user.id);
    setCreationResume(draft.propertyId ? draft : null);
    try {
      const rows = await listIncompleteOwnedProperties(user.id);
      if (generation === recoveryGeneration.current) setServerIncompleteProperties(rows);
    } catch {
      // Local partial creation remains usable when this optional recovery
      // lookup is unavailable; membership loading handles the main error state.
    }
  }, [user.id]);
  const createPropertyDirtyChange = useCallback((dirty: boolean, partial = false) => {
    setFormDirty('create-property', dirty);
    setPartialPropertyCreation(dirty && partial);
  }, [setFormDirty]);
  const globalSettingsDirtyChange = useCallback((dirty: boolean) => setFormDirty('global-settings', dirty), [setFormDirty]);
  const houseSettingsDirtyChange = useCallback((form: 'house-settings' | 'invitation' | 'maintenance' | 'private', dirty: boolean) => setFormDirty(form, dirty), [setFormDirty]);
  const requestNavigation = useCallback((action: () => void, onCancel?: () => void) => {
    // An in-flight creation and its post-create reload own the current form
    // instance. Letting an old completion survive a new form would delete the
    // new draft and navigate to the old property. Keep the user on this page.
    if (creationBusyRef.current) return false;
    if (!dirtyFormRef.current) return action();
    const active = document.activeElement;
    if (active instanceof HTMLElement && active.matches('input, select, textarea')) lastFormFocusRef.current = active;
    pendingNavigationRef.current = action;
    pendingCancelRef.current = onCancel ?? null;
    setPendingNavigation(() => action);
  }, []);
  const handleCreationBusyChange = useCallback((busy: boolean) => { creationBusyRef.current = busy; }, []);
  const cancelNavigation = useCallback(() => {
    const onCancel = pendingCancelRef.current;
    pendingNavigationRef.current = null;
    pendingCancelRef.current = null;
    setPendingNavigation(null);
    onCancel?.();
  }, []);
  const discardAndNavigate = useCallback(() => {
    const action = pendingNavigationRef.current;
    const discardedForm = dirtyFormRef.current;
    pendingNavigationRef.current = null;
    pendingCancelRef.current = null;
    setPendingNavigation(null);
    if (!action) return;
    // App-level direct exits (Market/invitation) call back into this guard.
    // The user has already confirmed this exact action, so nested checks must
    // see it as authorised rather than opening a second identical dialog.
    dirtyFormRef.current = null;
    let result: void | boolean;
    try { result = action(); } catch (cause) { dirtyFormRef.current = discardedForm; throw cause; }
    if (result === false) {
      // The target could not be applied (for example an inaccessible
      // notification). Keep both the form and its future leave protection.
      dirtyFormRef.current = discardedForm;
      return;
    }
    if (discardedForm === 'create-property' && !readCreationDraft(user.id).propertyId) {
      try { sessionStorage.removeItem(creationDraftKey(user.id)); } catch { /* no-op */ }
    }
    // A property row may already exist after a unit insert failure. Preserve
    // that recovery pointer; discarding the form is not deleting the property.
    clearDirty();
    void refreshCreationRecovery();
  }, [clearDirty, refreshCreationRecovery, user.id]);

  useEffect(() => {
    if (!onNavigationGuardChange) return;
    onNavigationGuardChange({
      hasDirtyForm: () => Boolean(dirtyFormRef.current),
      isCreationBusy: () => creationBusyRef.current,
      requestNavigation,
    });
    return () => onNavigationGuardChange(null);
  }, [onNavigationGuardChange, requestNavigation]);

  useEffect(() => {
    const rememberFormField = (event: FocusEvent) => {
      const target = event.target;
      if (target instanceof HTMLElement && target.matches('input, select, textarea') && !dialogRef.current?.contains(target)) {
        lastFormFocusRef.current = target;
      }
    };
    document.addEventListener('focusin', rememberFormField);
    return () => document.removeEventListener('focusin', rememberFormField);
  }, []);

  useEffect(() => {
    if (!dirtyForm) return;
    const beforeUnload = (event: BeforeUnloadEvent) => { event.preventDefault(); event.returnValue = ''; };
    window.addEventListener('beforeunload', beforeUnload);
    return () => window.removeEventListener('beforeunload', beforeUnload);
  }, [dirtyForm]);

  useEffect(() => {
    if (!pendingNavigation) return;
    const previousFocus = document.activeElement as HTMLElement | null;
    keepEditingRef.current?.focus();
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') { event.preventDefault(); cancelNavigation(); return; }
      if (event.key !== 'Tab') return;
      const focusable = dialogRef.current?.querySelectorAll<HTMLElement>('button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex="0"]');
      if (!focusable?.length) return;
      const first = focusable[0]; const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
    };
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('keydown', onKeyDown);
      requestAnimationFrame(() => {
        const formFocus = lastFormFocusRef.current;
        if (formFocus?.isConnected) formFocus.focus();
        else if (previousFocus?.isConnected) previousFocus.focus();
        else document.getElementById('main-content')?.focus();
        lastFormFocusRef.current = null;
      });
    };
  }, [pendingNavigation, cancelNavigation]);

  const safeSection = roleSafeHubSection(role, section);
  const route: HomeRoute = {
    destination,
    propertyId: hubOpen ? selected?.property_id : undefined,
    unitId: hubOpen ? activeHubUnitId ?? undefined : undefined,
    tenancyId: hubOpen && destination === 'messages' ? messageFocus?.tenancyId ?? (!messageOverview ? selected?.tenancy_id ?? undefined : undefined) : undefined,
    section: hubOpen ? safeSection : undefined,
  };
  routeRef.current = route;

  useEffect(() => {
    const hash = homeHash(route);
    if (window.location.hash !== hash) history.replaceState(null, '', `${window.location.pathname}${window.location.search}${hash}`);
    onRouteChange?.(hash);
  }, [destination, hubOpen, selected?.property_id, activeHubUnitId, section, messageFocus?.tenancyId, messageOverview]); // Route serialization only.

  const portfolioVisible = destination === 'properties' && !hubOpen && !creating && !historyTenancyId;
  useLayoutEffect(() => {
    if (portfolioVisible) {
      if (previousDetailView.current) {
        window.scrollTo(0, portfolioScrollY.current);
        previousDetailView.current = false;
      }
      return;
    }
    if (!previousDetailView.current) portfolioScrollY.current = window.scrollY;
    previousDetailView.current = true;
    if (hubOpen || creating || destination !== 'properties' || historyTenancyId) {
      window.scrollTo(0, 0);
    }
  }, [portfolioVisible, hubOpen, creating, destination, historyTenancyId]);

  useEffect(() => {
    const onHashChange = () => {
      const next = parseHomeHash();
      if (!next) return;
      if (creationBusyRef.current) {
        const currentHash = routeRef.current ? homeHash(routeRef.current) : window.location.hash;
        history.replaceState(null, '', `${window.location.pathname}${window.location.search}${currentHash}`);
        return;
      }
      if (dirtyFormRef.current && routeRef.current && window.location.hash !== homeHash(routeRef.current)) {
        const currentHash = routeRef.current ? homeHash(routeRef.current) : window.location.hash;
        history.replaceState(null, '', `${window.location.pathname}${window.location.search}${currentHash}`);
        requestNavigation(() => applyHashRoute(next));
        return;
      }
      applyHashRoute(next);
    };
    const applyHashRoute = (next: NonNullable<ReturnType<typeof parseHomeHash>>) => {
      const target = routeMembership(next, memberships);
      if ((next.unitId || next.propertyId || next.tenancyId || next.section) && !target) {
        // An in-place hash edit must not leave a forbidden/unknown Unit in the
        // address bar after the visible context safely falls back to A.
        const currentHash = routeRef.current ? homeHash(routeRef.current) : '#/properties';
        if (window.location.hash !== currentHash) {
          history.replaceState(null, '', `${window.location.pathname}${window.location.search}${currentHash}`);
          onRouteChange?.(currentHash);
        }
        return false;
      }
      clearDirty();
      const nextRole = target ? toAppRole(target.role) : role;
      const nextSection = roleSafeHubSection(nextRole, next.section);
      if (target) {
        setHubUnitId(next.unitId ?? null);
        setRole(nextRole);
        setSelectionCleared(current => ({ ...current, [nextRole]: false }));
        setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(target) }));
      }
      setDestination(next.destination);
      const nextIsMessages = next.destination === 'messages' || next.section === 'messages';
      setMessageOverview(false);
      if (nextIsMessages && next.tenancyId) {
        setMessageFocus({ tenancyId: next.tenancyId, nonce: Date.now() });
      } else if (!next.tenancyId) {
        setMessageFocus(null);
      }
      if (next.section) setSection(nextSection);
      if (next.unitId || next.propertyId || next.section || next.destination === 'messages') setHubOpen(true);
      if (next.section && nextSection !== next.section) {
        const safeHash = homeHash({ ...next, section: nextSection });
        history.replaceState(null, '', `${window.location.pathname}${window.location.search}${safeHash}`);
        onRouteChange?.(safeHash);
      }
      return true;
    };
    window.addEventListener('hashchange', onHashChange);
    return () => window.removeEventListener('hashchange', onHashChange);
  }, [memberships, clearDirty, requestNavigation]);

  async function load(silent = false, options?: { suppressSelectionFallbackFor?: 'landlord' | 'tenant' }): Promise<Membership[]> {
    const generation = ++loadGeneration.current;
    if (!silent) setLoading(true);
    setLoadError(false);
    try {
      const [rows, profile] = await Promise.all([loadMemberships(), loadProfile(user)]);
      if (generation !== loadGeneration.current) return [];
      setMemberships(rows);
      setDisplayName(profile.display_name);
      setPreferredLanguage(profile.preferred_language);
      setSelectedIds(current => {
        const next = { ...current };
        for (const currentRole of ['landlord', 'tenant'] as const) {
          const available = rows.filter(row => toAppRole(row.role) === currentRole);
          if (!available.some(row => membershipContextKey(row) === next[currentRole])) {
            next[currentRole] = options?.suppressSelectionFallbackFor === currentRole
              ? null
              : available[0] ? membershipContextKey(available[0]) : null;
          }
        }
        return next;
      });
      if (!initialRoleResolved.current) {
        initialRoleResolved.current = true;
        const initial = initialRouteRef.current;
        const routeRow = routeMembership(initial, rows);
        if (routeRow && initial) {
          const nextRole = toAppRole(routeRow.role);
          const initialSection = roleSafeHubSection(nextRole, initial.section);
          setSection(initialSection);
          setHubUnitId(initial?.unitId ?? null);
          setRole(nextRole);
          setSelectionCleared(current => ({ ...current, [nextRole]: false }));
          setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(routeRow) }));
          if (initial?.unitId || initial?.propertyId || initial?.section || initial?.destination === 'messages') setHubOpen(true);
          if (initial?.destination === 'messages' || initial.section === 'messages') {
            setDestination(initial.destination === 'messages' ? 'messages' : 'properties');
            setSection('messages');
            setMessageOverview(false);
            if (initial.tenancyId) setMessageFocus({ tenancyId: initial.tenancyId, nonce: Date.now() });
          }
        } else {
          const landlordRows = rows.some(row => toAppRole(row.role) === 'landlord');
          const tenantRows = rows.some(row => toAppRole(row.role) === 'tenant');
          if (!landlordRows && tenantRows) setRole('tenant');
          if (initial?.unitId || initial?.propertyId || initial?.tenancyId || initial?.section) {
            setHubOpen(false);
            setSection('overview');
            setDestination('properties');
          }
        }
      }
      return rows;
    } catch {
      if (generation === loadGeneration.current) setLoadError(true);
      return [];
    } finally {
      if (generation === loadGeneration.current && !silent) setLoading(false);
    }
  }

  useEffect(() => {
    void load();
    void refreshCreationRecovery();
    return () => { loadGeneration.current += 1; };
    // The account owns this initial load; retry uses the same function.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [user.id]);

  useEffect(() => {
    let active = true;
    if (!hasLandlord) { setListings([]); return; }
    listManagedListings().then(rows => { if (active) setListings(rows); }).catch(() => { if (active) setListings([]); });
    return () => { active = false; };
  }, [user.id, hasLandlord]);

  function chooseRow(row: Membership, open: boolean) {
    requestNavigation(() => applyChooseRow(row, open));
  }

  function applyChooseRow(row: Membership, open: boolean) {
    const nextRole = toAppRole(row.role);
    const contextRow = nextRole === 'landlord'
      ? memberships.find(item => item.role === 'landlord' && item.property_id === row.property_id && item.unit_id === null) ?? row
      : row;
    setRole(nextRole);
    setSelectionCleared(current => ({ ...current, [nextRole]: false }));
    setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(contextRow) }));
    setDestination('properties');
    setHistoryTenancyId(null);
    setMessageFocus(null);
    setMessageOverview(false);
    setHubUnitId(row.unit_id);
    if (open) {
      setSection('overview');
      setHubOpen(true);
      setCreating(false);
    }
  }

  function handlePropertyDeleted(deletedPropertyId: string) {
    clearDirty();
    setMemberships(current => current.filter(row => !(toAppRole(row.role) === 'landlord' && row.property_id === deletedPropertyId)));
    setSelectedIds(current => ({ ...current, landlord: null }));
    setSelectionCleared(current => ({ ...current, landlord: true }));
    setHubOpen(false);
    setHubUnitId(undefined);
    setCreating(false);
    setDestination('properties');
    setHistoryTenancyId(null);
    setMessageFocus(null);
    setMessageOverview(false);
    void load(true, { suppressSelectionFallbackFor: 'landlord' });
  }

  function handleUnitDeleted(deletedUnitId: string, wasCurrent: boolean) {
    if (!wasCurrent) {
      void load(true);
      return;
    }
    const nextUnit = roleRows.find(row => row.property_id === selected?.property_id && row.unit_id !== deletedUnitId);
    clearDirty();
    setMemberships(current => current.filter(row => !(toAppRole(row.role) === 'landlord' && row.unit_id === deletedUnitId)));
    if (nextUnit) {
      setSelectionCleared(current => ({ ...current, landlord: false }));
      setSelectedIds(current => ({ ...current, landlord: membershipContextKey(nextUnit) }));
      setHubUnitId(nextUnit.unit_id);
      setSection('overview');
      void load(true);
      return;
    }
    setSelectedIds(current => ({ ...current, landlord: null }));
    setSelectionCleared(current => ({ ...current, landlord: true }));
    setHubOpen(false);
    setHubUnitId(null);
    setDestination('properties');
    setHistoryTenancyId(null);
    setMessageFocus(null);
    setMessageOverview(false);
    void load(true, { suppressSelectionFallbackFor: 'landlord' });
  }

  function changeRole(nextRole: 'landlord' | 'tenant') {
    requestNavigation(() => applyRoleChange(nextRole));
  }

  function applyRoleChange(nextRole: 'landlord' | 'tenant') {
    clearDirty();
    // A role is also an empty-state workspace: future tenants need invitation
    // and application links before their first active membership exists.
    setRole(nextRole);
    setSelectionCleared(current => ({ ...current, [nextRole]: false }));
    setDestination('properties');
    setHubOpen(false);
    setHubUnitId(undefined);
    setCreating(false);
    setHistoryTenancyId(null);
    setMessageFocus(null);
    setMessageOverview(false);
    const rows = memberships.filter(row => toAppRole(row.role) === nextRole);
    if (rows.length && !rows.some(row => membershipContextKey(row) === selectedIds[nextRole])) {
      setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(rows[0]) }));
    }
  }

  function navigate(next: AppDestination) {
    if (next === 'market') {
      requestNavigation(() => onOpenMarket?.());
      return;
    }
    requestNavigation(() => applyNavigate(next));
  }

  function applyNavigate(next: AppDestination) {
    clearDirty();
    if (next === 'settings') {
      setHubOpen(false);
      setCreating(false);
    }
    setDestination(next);
    setMessageOverview(false);
    if (next !== 'messages') setMessageFocus(null);
    setNotificationSignal(0);
    if (next === 'properties') { setHubOpen(false); setCreating(false); setHistoryTenancyId(null); }
    if (next === 'messages') {
      const currentUnread = selected
        ? (selected.property_id ? (unread.byProperty[selected.property_id] ?? 0) : 0) > 0
          || (selected.unit_id ? (unread.byUnit[selected.unit_id] ?? 0) > 0 : false)
        : false;
      let target = selected;
      if (!currentUnread) {
        const nextRow = memberships.find(row => row.property_id && (unread.byProperty[row.property_id] ?? 0) > 0)
          ?? memberships.find(row => row.unit_id && (unread.byUnit[row.unit_id] ?? 0) > 0);
        if (nextRow) {
          target = nextRow;
          const nextRole = toAppRole(nextRow.role);
          setRole(nextRole);
          setSelectionCleared(current => ({ ...current, [nextRole]: false }));
          setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(nextRow) }));
        }
      }
      if (target) { setSection('messages'); setHubOpen(true); }
      else setHubOpen(false);
    }
  }

  function navigateNotification(target: NotificationNavigation) {
    // Notification open is async and intentionally happens outside App's
    // hashchange listener. Route the resulting context change through the
    // same dirty-form decision as every other direct Home exit.
    requestNavigation(() => applyNotificationNavigation(target));
  }

  function applyNotificationNavigation(target: NotificationNavigation) {
    const propertyCandidates = memberships.filter(row => !target.propertyId || row.property_id === target.propertyId);
    const candidates = propertyCandidates.filter(row => !target.unitId || row.unit_id === target.unitId);
    const matching = (target.tenancyId ? candidates.find(row => row.tenancy_id === target.tenancyId) : undefined)
      ?? candidates.find(row => toAppRole(row.role) === 'landlord')
      // New property-scoped notifications carry property_id even though the
      // landlord membership row has unit_id=null. Legacy/mock targets without
      // property_id must still match an exact membership instead of guessing.
      ?? propertyCandidates.find(row => toAppRole(row.role) === 'landlord' && (!target.unitId || target.propertyId))
      ?? (!target.tenancyId && target.resourceType !== 'invitation' ? candidates[0] : undefined);
    if (!matching) return false;
    clearDirty();
    const nextRole = toAppRole(matching.role);
    setRole(nextRole);
    setSelectionCleared(current => ({ ...current, [nextRole]: false }));
    setSelectedIds(current => ({ ...current, [nextRole]: membershipContextKey(matching) }));
    setHubUnitId(target.unitId ?? matching.unit_id ?? null);
    setHubOpen(true);
    setCreating(false);
    setHistoryTenancyId(null);
    const nonce = Date.now();
    if (target.resourceType === 'message' && target.tenancyId) {
      setMessageFocus({ tenancyId: target.tenancyId, nonce });
      setSection('messages');
      setDestination('messages');
    } else if (target.resourceType === 'maintenance_request') {
      setMaintenanceFocus({ requestId: target.resourceId, nonce });
      setSection('repairs');
      setDestination('properties');
    } else if (target.resourceType === 'invitation' && nextRole === 'landlord') {
      setSection('invitations');
      setDestination('properties');
    }
    setHubRequest({ section: target.resourceType === 'message' ? 'messages' : target.resourceType === 'maintenance_request' ? 'repairs' : 'invitations', nonce });
    return true;
  }

  const handleTenancyUnavailable = useCallback((tenancyId: string) => {
    setMessageFocus(current => current?.tenancyId === tenancyId ? null : current);
    setMessageOverview(true);
  }, []);

  const openNotifications = () => setNotificationSignal(value => value + 1);
  const notificationCenter = <NotificationCenter key={user.id} userId={user.id} onNavigate={navigateNotification} openSignal={notificationSignal} />;
  const showHub = hubOpen && selected && !creating && (destination === 'properties' || destination === 'messages') && !historyTenancyId;
  const roleSwitcher = <div className="role-switcher" aria-label={t('home.contextIsolation')}>
    <button type="button" className={role === 'landlord' ? 'is-active' : ''} aria-pressed={role === 'landlord'} onClick={() => changeRole('landlord')}>{t('home.roleLandlord')}</button>
    <button type="button" className={role === 'tenant' ? 'is-active' : ''} aria-pressed={role === 'tenant'} onClick={() => changeRole('tenant')}>{t('home.roleTenant')}</button>
  </div>;

  return <AppShell destination={destination} role={role} unreadCount={unread.total} onNavigate={navigate} actions={notificationCenter}>
    {roleSwitcher}
    <p className="messages-unread-announcer" role="status" aria-live="polite" aria-atomic="true">{unread.total > 0 ? t('messages.unread', { count: unread.total }) : ''}</p>
    {loading ? <StatePanel icon="home" title={t('common.loading')} body={t('home.loadingMemberships')} /> : loadError ? <StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('gallery.errorBody')} action={<Button variant="secondary" onClick={() => void load()}>{t('common.retryLoad')}</Button>} /> : <>
      {destination === 'properties' && <div className="properties-route">
        <div hidden={hubOpen || creating || Boolean(historyTenancyId)}>
          <PortfolioView
            groups={groups}
            allGroups={groups}
            role={role}
            selectedKey={selected ? membershipContextKey(selected) : ''}
            unreadByUnit={unread.byUnit}
            unreadByProperty={unread.byProperty}
            listings={role === 'landlord' ? listings : []}
            creationRecovery={creationRecoveryRows}
            onResumeCreation={propertyId => {
              setRecoveryProperty(creationRecoveryRows.find(property => property.propertyId === propertyId) ?? null);
              setCreationOpenKey(value => value + 1);
              setCreating(true);
              setHubOpen(false);
            }}
            onOpen={row => chooseRow(row, true)}
            onSelectOnly={row => chooseRow(row, false)}
            onAdd={role === 'landlord' ? () => { setRecoveryProperty(null); setCreationOpenKey(value => value + 1); setCreating(true); setHubOpen(false); } : undefined}
            onOpenInvitation={onOpenInvitation}
            onBrowseMarket={onOpenMarket}
            onOpenApplications={onOpenMarket}
            endedCount={endedConversations.length}
            onViewHistory={() => setHistoryTenancyId(endedConversations[0]?.tenancy.id ?? null)}
          />
        </div>
        {creating && role === 'landlord' && <CreatePropertyView key={creationOpenKey} session={session} recoveryProperty={recoveryProperty} onDirtyChange={createPropertyDirtyChange} onBusyChange={handleCreationBusyChange} onBack={() => requestNavigation(() => { void refreshCreationRecovery(); setCreating(false); })} onCreated={async propertyId => {
          try {
            setCreationResume(null);
            setServerIncompleteProperties(current => current.filter(property => property.propertyId !== propertyId));
            setRecoveryProperty(null);
            const rows = await load();
            const created = rows.find(row => row.property_id === propertyId);
            setCreating(false);
            if (created) applyChooseRow(created, true);
            clearDirty();
          } finally {
            creationBusyRef.current = false;
          }
        }} />}
        {showHub && hubMembership && <PropertyHub
          session={session}
          membership={hubMembership}
          propertyMemberships={propertyMemberships}
          initialSection={safeSection}
          selectedUnitId={activeHubUnitId}
          onSelectUnit={setHubUnitId}
          request={hubRequest}
          messageFocus={messageFocus}
          messageOverview={messageOverview}
          onTenancyUnavailable={handleTenancyUnavailable}
          maintenanceFocus={maintenanceFocus}
          onBack={() => requestNavigation(() => { clearDirty(); setHubOpen(false); setDestination('properties'); setHistoryTenancyId(null); })}
          onSelectMembership={row => chooseRow(row, true)}
          onRequestSectionChange={next => requestNavigation(() => {
            clearDirty();
            setSection(next);
          })}
          onOpenListingManager={(_unitId, overview, layout) => requestNavigation(() => selected && onOpenLandlordMarket?.({
            propertyId: selected.property_id,
            unitId: activeHubUnitId,
            overview,
            layout,
            propertyName: selected.property_name,
          }))}
          onDirtyChange={houseSettingsDirtyChange}
          onUnreadSummary={handleUnreadSummary}
          onDataChanged={() => void load(true)}
          onPropertyDeleted={handlePropertyDeleted}
          onUnitDeleted={handleUnitDeleted}
        />}
        {historyTenancyId && <Card className="tenant-history"><Button variant="ghost" onClick={() => setHistoryTenancyId(null)}>{t('propertyHub.back')}</Button><h1>{t('tenantHome.endedTitle')}</h1><p>{t('tenantHome.endedBody')}</p><Messages session={session} tenancyId={historyTenancyId} focusNonce={Date.now()} onUnreadSummary={handleUnreadSummary} /></Card>}
      </div>}

      {destination === 'messages' && <div className="messages-route">
        {showHub && hubMembership ? <PropertyHub
          session={session}
          membership={hubMembership}
          propertyMemberships={propertyMemberships}
          initialSection="messages"
          selectedUnitId={activeHubUnitId}
          onSelectUnit={setHubUnitId}
          request={hubRequest}
          messageFocus={messageFocus}
          messageOverview={messageOverview}
          onTenancyUnavailable={handleTenancyUnavailable}
          maintenanceFocus={maintenanceFocus}
          onBack={() => requestNavigation(() => { clearDirty(); setHubOpen(false); setDestination('properties'); })}
          onSelectMembership={row => chooseRow(row, true)}
          onRequestSectionChange={next => requestNavigation(() => {
            clearDirty();
            setSection(next);
          })}
          onOpenListingManager={(_unitId, overview, layout) => requestNavigation(() => selected && onOpenLandlordMarket?.({
            propertyId: selected.property_id,
            unitId: activeHubUnitId,
            overview,
            layout,
            propertyName: selected.property_name,
          }))}
          onDirtyChange={houseSettingsDirtyChange}
          onUnreadSummary={handleUnreadSummary}
          onDataChanged={() => void load(true)}
          onPropertyDeleted={handlePropertyDeleted}
          onUnitDeleted={handleUnitDeleted}
        /> : <Card className="empty-home-card"><h1>{t('nav.messages')}</h1><p>{t('messages.selectHome')}</p>{role === 'tenant' && <Button onClick={() => onOpenInvitation?.()}>{t('tenantHome.invitation')}</Button>}</Card>}
      </div>}

      {destination === 'tasks' && <TasksView role={role} onOpenNotifications={openNotifications} onOpenMarket={() => role === 'landlord' ? onOpenLandlordMarket?.() : onOpenMarket?.()} onOpenProperties={() => navigate('properties')} />}
      {destination === 'settings' && <SettingsView
        session={session}
        displayName={displayName}
        preferredLanguage={preferredLanguage}
        hasLandlord={hasLandlord}
        hasTenant={hasTenant}
        role={role}
        onRoleChange={changeRole}
        onDirtyChange={globalSettingsDirtyChange}
        onProfileSaved={(name, nextLanguage) => { clearDirty(); setDisplayName(name); setPreferredLanguage(nextLanguage); }}
        onSignedOut={() => requestNavigation(() => { clearDirty(); onSignedOut(); })}
        onOpenNotifications={() => requestNavigation(openNotifications)}
        onOpenInvitation={() => requestNavigation(() => { clearDirty(); onOpenInvitation?.(); })}
      />}
    </>}
    {pendingNavigation && <div className="confirm-dialog-backdrop">
      <div ref={dialogRef} className="confirm-dialog" role="alertdialog" aria-modal="true" aria-labelledby="unsaved-title" aria-describedby="unsaved-body">
        <h2 id="unsaved-title">{language === 'zh-Hans' ? '放弃未保存的修改？' : 'Discard unsaved changes?'}</h2>
        <p id="unsaved-body">{partialPropertyCreation
          ? (language === 'zh-Hans' ? '房产可能已经创建，但单元尚未完成。离开后可通过本标签页组合页的“首单元待完成”卡片继续；已保存的恢复信息不会被删除。' : 'The property may already exist without its unit. You can resume from the incomplete-property card in this tab’s portfolio; the saved recovery details will remain available.')
          : language === 'zh-Hans' ? '当前表单还有未保存的内容。离开此页将丢弃这些修改。' : 'This form has unsaved changes. Leaving will discard them.'}</p>
        <div className="confirm-dialog__actions">
          <Button ref={keepEditingRef} variant="secondary" onClick={cancelNavigation}>{language === 'zh-Hans' ? '继续编辑' : 'Keep editing'}</Button>
          <Button variant="primary" onClick={discardAndNavigate}>{language === 'zh-Hans' ? '放弃修改并离开' : 'Discard & leave'}</Button>
        </div>
      </div>
    </div>}
  </AppShell>;
}

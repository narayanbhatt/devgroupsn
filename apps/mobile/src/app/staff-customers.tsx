import { useCallback, useEffect, useState } from 'react';
import { Alert, Pressable, Share, StyleSheet, Text, View } from 'react-native';

import { ChoiceField, FormError, FormNotice, FormScreen, LinkButton, TextField } from '@/components/form';
import { Body, CTAButton, EmptyState, SecondaryButton, SectionTitle } from '@/components/ui';
import {
  createInviteLink,
  formatCode,
  inviteCustomer,
  listCustomers,
  listInviteLinks,
  listJoinRequests,
  reviewJoinRequest,
  revokeInviteLink,
  setCustomerStatus,
  type CustomerLinkStatus,
  type CustomerRow,
  type InviteLink,
  type JoinRequestRow,
} from '@/data/business';
import { hasRole, useAuth } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { isEmail, isIndianMobile } from '@/lib/validation';
import { colors, radius, spacing, type } from '@/theme/tokens';

/** A business's customers: who wants to join, inviting new ones, and the customer list. */
export default function StaffCustomersScreen() {
  const { workplace, staffRoles, refreshProfile } = useAuth();
  const businessId = workplace?.businessId ?? '';
  const canInvite = hasRole(staffRoles, 'order_manager') || hasRole(staffRoles, 'support_agent');
  const active = workplace?.status === 'active';
  const [version, setVersion] = useState(0);
  const changed = useCallback(() => {
    setVersion((v) => v + 1);
    void refreshProfile();
  }, [refreshProfile]);

  return (
    <FormScreen>
      {canInvite && active && <JoinRequests businessId={businessId} version={version} onChange={changed} />}
      {canInvite && active && <InviteByPhone businessId={businessId} />}
      {canInvite && active && <JoinCodes businessId={businessId} businessName={workplace?.name ?? ''} />}
      {canInvite && !active && <FormNotice message="You can invite customers once Digitell approves your business." />}
      <CustomerList businessId={businessId} canChange={canInvite} version={version} onChange={changed} />
    </FormScreen>
  );
}

function JoinRequests({ businessId, version, onChange }: { businessId: string; version: number; onChange: () => void }) {
  const [rows, setRows] = useState<JoinRequestRow[]>([]);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    listJoinRequests(businessId)
      .then(setRows)
      .catch((e: Error) => setError(e.message));
  }, [businessId, version]);

  async function decide(r: JoinRequestRow, approve: boolean) {
    try {
      await reviewJoinRequest(r.id, approve);
      setRows((list) => list.filter((x) => x.id !== r.id));
      onChange();
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    }
  }

  if (rows.length === 0 && !error) return null;
  return (
    <>
      <SectionTitle>Asking to join ({rows.length})</SectionTitle>
      <FormError message={error} />
      {rows.map((r) => (
        <View key={r.id} style={styles.card}>
          <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>
            {r.name || 'No name given'}
            {r.forBusiness ? ' (for their business)' : ''}
          </Text>
          {r.phone && <Text style={[type.caption, { color: colors.textSecondary }]}>{r.phone}</Text>}
          {r.message && <Text style={[type.body, { color: colors.textPrimary }]}>“{r.message}”</Text>}
          <View style={{ flexDirection: 'row', gap: spacing.sm }}>
            <View style={{ flex: 1 }}>
              <CTAButton label="Let in" onPress={() => decide(r, true)} />
            </View>
            <View style={{ flex: 1 }}>
              <SecondaryButton label="Decline" onPress={() => decide(r, false)} />
            </View>
          </View>
        </View>
      ))}
    </>
  );
}

function InviteByPhone({ businessId }: { businessId: string }) {
  const [phone, setPhone] = useState('');
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [locale, setLocale] = useState<'hi' | 'en'>('hi');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function onInvite() {
    if (!phone.trim() && !email.trim()) return setError('Enter the customer’s mobile number or email.');
    if (phone.trim() && !isIndianMobile(phone)) return setError('Enter a 10-digit mobile number.');
    if (email.trim() && !isEmail(email)) return setError('Check the email address.');
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await inviteCustomer(businessId, phone, email, name, locale);
      setNotice(`Invite sent. They’ll see your shop when they sign in with ${phone.trim() || email.trim()}.`);
      setPhone('');
      setEmail('');
      setName('');
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <SectionTitle>Invite a customer</SectionTitle>
      <TextField label="Mobile number" value={phone} onChangeText={setPhone} keyboardType="phone-pad" maxLength={14} />
      <TextField
        label="Or email"
        value={email}
        onChangeText={setEmail}
        autoCapitalize="none"
        keyboardType="email-address"
        hint="Use the one they sign in to Digitell with."
      />
      <TextField label="Name (only your staff see this)" value={name} onChangeText={setName} maxLength={200} />
      <ChoiceField
        label="Message language"
        value={locale}
        options={[
          { value: 'hi', label: 'हिन्दी' },
          { value: 'en', label: 'English' },
        ]}
        onChange={setLocale}
      />
      <FormError message={error} />
      <FormNotice message={notice} />
      <CTAButton label={busy ? 'Sending…' : 'Send invite'} onPress={onInvite} disabled={busy} />
    </>
  );
}

function JoinCodes({ businessId, businessName }: { businessId: string; businessName: string }) {
  const [links, setLinks] = useState<InviteLink[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [version, setVersion] = useState(0);

  useEffect(() => {
    listInviteLinks(businessId)
      .then(setLinks)
      .catch((e: Error) => setError(e.message));
  }, [businessId, version]);

  async function onCreate() {
    setBusy(true);
    setError(null);
    try {
      await createInviteLink(businessId, 'Shop counter');
      setVersion((v) => v + 1);
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  function onShare(l: InviteLink) {
    void Share.share({
      message: `Join ${businessName} on Digitell to see our catalogue and order. Install the Digitell app and enter the code ${formatCode(l.code)}.`,
    });
  }

  function onRevoke(l: InviteLink) {
    Alert.alert('Stop this code?', 'People who already joined stay. Nobody new can use it.', [
      { text: 'Cancel', style: 'cancel' },
      {
        text: 'Stop code',
        style: 'destructive',
        onPress: () =>
          revokeInviteLink(l.id)
            .then(() => setVersion((v) => v + 1))
            .catch((e: Error) => setError(e.message)),
      },
    ]);
  }

  return (
    <>
      <SectionTitle>Shop code</SectionTitle>
      <Body muted>Put a code on your counter or share it on WhatsApp. You approve each person who uses it.</Body>
      <FormError message={error} />
      {links.map((l) => (
        <View key={l.id} style={styles.card}>
          <Text style={styles.code} selectable accessibilityLabel={`Code ${l.code.split('').join(' ')}`}>
            {formatCode(l.code)}
          </Text>
          <Text style={[type.caption, { color: colors.textSecondary }]}>
            {l.label ? `${l.label} · ` : ''}Used {l.useCount} time{l.useCount === 1 ? '' : 's'}
            {l.expiresAt ? ` · works until ${new Date(l.expiresAt).toLocaleDateString('en-IN')}` : ''}
          </Text>
          <View style={{ flexDirection: 'row', gap: spacing.lg }}>
            <LinkButton label="Share" onPress={() => onShare(l)} />
            <LinkButton label="Stop code" onPress={() => onRevoke(l)} />
          </View>
        </View>
      ))}
      {links.length === 0 && <SecondaryButton label={busy ? 'Making a code…' : 'Make a shop code'} onPress={() => !busy && onCreate()} />}
    </>
  );
}

const STATUS_OPTIONS: { value: CustomerLinkStatus; label: string }[] = [
  { value: 'active', label: 'Customers' },
  { value: 'blocked', label: 'Blocked' },
  { value: 'left', label: 'Left' },
];

function CustomerList({
  businessId,
  canChange,
  version,
  onChange,
}: {
  businessId: string;
  canChange: boolean;
  version: number;
  onChange: () => void;
}) {
  const [status, setStatus] = useState<CustomerLinkStatus>('active');
  const [search, setSearch] = useState('');
  const [rows, setRows] = useState<CustomerRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    // Wait for typing to pause, so a slow connection isn't asked once per letter.
    const t = setTimeout(() => {
      listCustomers(businessId, search, status)
        .then((r) => !cancelled && setRows(r))
        .catch((e: Error) => !cancelled && setError(e.message));
    }, 400);
    return () => {
      cancelled = true;
      clearTimeout(t);
    };
  }, [businessId, search, status, version]);

  function onToggle(c: CustomerRow) {
    const block = c.status === 'active';
    Alert.alert(
      block ? 'Block this customer?' : 'Let this customer back in?',
      block ? 'They will no longer see your catalogue or send enquiries. Their past orders stay.' : 'They will see your catalogue again.',
      [
        { text: 'Cancel', style: 'cancel' },
        {
          text: block ? 'Block' : 'Let back in',
          style: block ? 'destructive' : 'default',
          onPress: () =>
            setCustomerStatus(businessId, c.userId, block ? 'blocked' : 'active')
              .then(onChange)
              .catch((e: Error) => setError(e.message)),
        },
      ],
    );
  }

  return (
    <>
      <SectionTitle>Your customers</SectionTitle>
      <ChoiceField label="Show" value={status} options={STATUS_OPTIONS} onChange={setStatus} />
      <TextField label="Search by name or number" value={search} onChangeText={setSearch} autoCorrect={false} />
      <FormError message={error} />
      {rows?.length === 0 && (
        <EmptyState title={search ? 'No match' : 'No customers here yet'} hint={search ? undefined : 'Invite customers by number or share your shop code.'} />
      )}
      {rows?.map((c) => (
        <View key={c.userId} style={[styles.card, { flexDirection: 'row', alignItems: 'center' }]}>
          <View style={{ flex: 1 }}>
            <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>{c.name || 'No name'}</Text>
            <Text style={[type.caption, { color: colors.textSecondary }]}>
              {[c.phone, c.email].filter(Boolean).join(' · ')}
              {` · since ${new Date(c.joinedAt).toLocaleDateString('en-IN')}`}
            </Text>
          </View>
          {canChange && c.status !== 'left' && (
            <Pressable accessibilityRole="button" onPress={() => onToggle(c)} hitSlop={8}>
              <Text style={[type.caption, { color: c.status === 'active' ? colors.error : colors.brandPrimary, fontWeight: '600' }]}>
                {c.status === 'active' ? 'Block' : 'Unblock'}
              </Text>
            </Pressable>
          )}
        </View>
      ))}
    </>
  );
}

const styles = StyleSheet.create({
  card: {
    gap: spacing.sm,
    padding: spacing.md,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: radius.md,
    backgroundColor: colors.surfacePrimary,
  },
  code: { ...type.h1, color: colors.brandPrimary, letterSpacing: 4, fontVariant: ['tabular-nums'] },
});

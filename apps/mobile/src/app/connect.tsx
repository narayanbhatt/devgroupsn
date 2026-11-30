import { router } from 'expo-router';
import { useState } from 'react';
import Ionicons from '@expo/vector-icons/Ionicons';
import { Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { ChoiceField, FormError, FormNotice, FormScreen, LinkButton, TextField } from '@/components/form';
import { CTAButton, PageHeading, Pill, SecondaryButton } from '@/components/ui';
import { acceptInvite, cleanCode, declineInvite, joinWithCode, previewCode, type CodePreview } from '@/data/business';
import { hasRole, ROLE_LABEL, useAuth, type PendingInvite } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { colors, radius, spacing, type } from '@/theme/tokens';

/**
 * Where someone lands before any business has onboarded them, and where anyone goes to
 * accept an invite or join with a code. Customers can't find shops on their own:
 * a business invites them by phone number, or shares a code.
 */
export default function ConnectScreen() {
  const { session, profile, invites, joinRequests, shops, workplaces, signOut } = useAuth();
  const linked = shops.length + workplaces.length > 0;
  // Chosen on the welcome screen ("I run a shop or business") and kept with the account.
  const seller = session?.user.user_metadata?.signup_intent === 'sell';
  const firstName = profile?.full_name?.split(' ')[0];

  const business = (
    <BusinessPrompt key="business" prominent={seller && !linked && invites.length === 0} />
  );

  return (
    <FormScreen muted>
      {!linked && (
        <PageHeading
          title={firstName ? `Welcome, ${firstName}` : 'Welcome'}
          subtitle={
            invites.length > 0
              ? `${invites.length === 1 ? 'One shop has' : `${invites.length} shops have`} invited you.`
              : seller
                ? 'Set up your business to start taking enquiries.'
                : 'Join a shop to see its catalogue. Shops invite you by mobile number, or give you a code.'
          }
        />
      )}

      {seller && !linked && invites.length === 0 && business}

      {invites.map((i) => (
        <InviteCard key={i.id} invite={i} />
      ))}

      {joinRequests.map((j) => (
        <View key={j.id} style={[styles.card, { flexDirection: 'row', gap: spacing.md, alignItems: 'center' }]}>
          <Ionicons name="time-outline" size={24} color={colors.info} />
          <View style={{ flex: 1 }}>
            <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>{j.businessName}</Text>
            <Text style={[type.caption, { color: colors.textSecondary }]}>
              Waiting for the shop to let you in. This page updates when it does.
            </Text>
          </View>
        </View>
      ))}

      <View style={styles.card}>
        <View style={{ gap: 2 }}>
          <Text style={[type.h3, { color: colors.textPrimary }]}>Have a shop code?</Text>
          <Text style={[type.label, { color: colors.textSecondary, fontWeight: '400' }]}>
            8 letters and numbers, from the shop’s poster or WhatsApp message.
          </Text>
        </View>
        <JoinWithCode />
      </View>

      {!(seller && !linked && invites.length === 0) && business}

      {!linked && (
        <>
          <View style={{ flex: 1 }} />
          <Text style={[type.caption, { color: colors.textSecondary, textAlign: 'center' }]}>
            Signed in as {profile?.phone || profile?.email}. Invites are matched to this number or email.
          </Text>
          <LinkButton label="Sign out" onPress={signOut} />
        </>
      )}
    </FormScreen>
  );
}

/** "Run a shop?" Either a big card (people who said they sell) or a quiet row at the bottom. */
function BusinessPrompt({ prominent }: { prominent: boolean }) {
  if (prominent) {
    return (
      <View style={[styles.card, { borderColor: colors.brandPrimary, borderWidth: 2 }]}>
        <View style={styles.bizIcon}>
          <Ionicons name="storefront-outline" size={26} color={colors.accentText} />
        </View>
        <Text style={[type.h3, { color: colors.textPrimary }]}>Set up your business</Text>
        <Text style={[type.body, { color: colors.textSecondary }]}>
          Two short steps. Then add products, invite your customers and take enquiries in one place. Free during the pilot.
        </Text>
        <CTAButton label="Set up my business" onPress={() => router.push('/business-register')} />
      </View>
    );
  }
  return (
    <Pressable
      accessibilityRole="button"
      onPress={() => router.push('/business-register')}
      style={({ pressed }) => [styles.card, styles.bizRow, pressed && { backgroundColor: colors.surfaceSecondary }]}>
      <Ionicons name="storefront-outline" size={24} color={colors.textPrimary} />
      <View style={{ flex: 1 }}>
        <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>Run a shop or business?</Text>
        <Text style={[type.caption, { color: colors.textSecondary }]}>Register it free</Text>
      </View>
      <Ionicons name="chevron-forward" size={20} color={colors.textPrimary} />
    </Pressable>
  );
}

/** Businesses the person may buy for: ones they run, or buy for as a purchaser. */
function useBuyingAs() {
  const { workplaces } = useAuth();
  return workplaces.filter((w) => w.status === 'active' && hasRole(w.roles, 'purchaser'));
}

function InviteCard({ invite }: { invite: PendingInvite }) {
  const { refreshProfile, chooseShop, chooseWorkplace, setStaffView } = useAuth();
  const buyingAs = useBuyingAs();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function accept(asBusiness: string | null) {
    setBusy(true);
    setError(null);
    try {
      const r = await acceptInvite(invite.id, asBusiness);
      if (r.status === 'expired') throw new Error('This invite has expired. Ask the shop to send it again.');
      await refreshProfile();
      if (invite.kind === 'staff') {
        chooseWorkplace(invite.businessId);
        setStaffView(true);
      } else {
        chooseShop(asBusiness ? `${invite.businessId}:${asBusiness}` : invite.businessId);
        setStaffView(false);
      }
      if (router.canGoBack()) router.back();
    } catch (e) {
      setError(friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  function decline() {
    Alert.alert('Decline this invite?', `${invite.businessName} won’t be told why.`, [
      { text: 'Cancel', style: 'cancel' },
      {
        text: 'Decline',
        style: 'destructive',
        onPress: async () => {
          try {
            await declineInvite(invite.id);
            await refreshProfile();
          } catch (e) {
            setError(friendlyError(e));
          }
        },
      },
    ]);
  }

  const staff = invite.kind === 'staff';
  const initials = invite.businessName
    .split(/\s+/)
    .slice(0, 2)
    .map((w) => w.charAt(0).toUpperCase())
    .join('');
  return (
    <View style={styles.card}>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md }}>
        <View style={styles.avatar}>
          <Text style={[type.body, { color: colors.textOnBrand, fontWeight: '700' }]}>{initials}</Text>
        </View>
        <View style={{ flex: 1 }}>
          <Text style={[type.h3, { color: colors.textPrimary }]}>{invite.businessName}</Text>
          {invite.invitedByName ? (
            <Text style={[type.caption, { color: colors.textSecondary }]}>Invited by {invite.invitedByName}</Text>
          ) : null}
        </View>
        <Pill label="New" tone="accent" />
      </View>
      <Text style={[type.body, { color: colors.textSecondary }]}>
        {staff
          ? `Invites you to join their team (${invite.roles.map((r) => ROLE_LABEL[r]).join(', ')}).`
          : 'See their catalogue, ask for prices and order from your phone.'}
      </Text>
      <FormError message={error} />
      {!staff &&
        buyingAs.map((b) => (
          <SecondaryButton key={b.businessId} label={`Accept for ${b.name}`} onPress={() => !busy && accept(b.businessId)} />
        ))}
      <View style={{ flexDirection: 'row', gap: spacing.md }}>
        <View style={{ flex: 1 }}>
          <SecondaryButton label="Decline" onPress={decline} />
        </View>
        <View style={{ flex: 1 }}>
          <CTAButton label={busy ? 'Joining…' : staff ? 'Join team' : 'Accept'} onPress={() => accept(null)} disabled={busy} />
        </View>
      </View>
    </View>
  );
}

function JoinWithCode() {
  const { refreshProfile, chooseShop, setStaffView } = useAuth();
  const buyingAs = useBuyingAs();
  const [code, setCode] = useState('');
  const [preview, setPreview] = useState<CodePreview | null>(null);
  const [asBusiness, setAsBusiness] = useState('me');
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function onCheck() {
    if (cleanCode(code).length !== 8) return setError('The code has 8 letters and numbers, like ABCD 2345.');
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      setPreview(await previewCode(code));
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  async function onJoin() {
    setBusy(true);
    setError(null);
    const as = asBusiness === 'me' ? null : asBusiness;
    try {
      const status = await joinWithCode(code, message, as);
      await refreshProfile();
      if (status === 'requested') {
        setNotice(`Request sent. ${preview!.name} will let you in soon.`);
        setPreview(null);
        setCode('');
        return;
      }
      chooseShop(as ? `${preview!.businessId}:${as}` : preview!.businessId);
      setStaffView(false);
      if (router.canGoBack()) router.back();
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  if (preview) {
    return (
      <View style={styles.card}>
        <Text style={[type.h3, { color: colors.textPrimary }]}>{preview.name}</Text>
        {preview.city && <Text style={[type.caption, { color: colors.textSecondary }]}>{preview.city}</Text>}
        {preview.alreadyCustomer && <FormNotice message="You already buy from this shop." />}
        {buyingAs.length > 0 && (
          <ChoiceField
            label="Join as"
            value={asBusiness}
            options={[{ value: 'me', label: 'Myself' }, ...buyingAs.map((b) => ({ value: b.businessId, label: b.name }))]}
            onChange={setAsBusiness}
          />
        )}
        {preview.requiresApproval && (
          <TextField
            label="Message to the shop (optional)"
            value={message}
            onChangeText={setMessage}
            placeholder="e.g. Ramesh from Bhiti village"
            maxLength={500}
          />
        )}
        <FormError message={error} />
        <CTAButton label={busy ? 'Sending…' : preview.requiresApproval ? 'Ask to join' : 'Join'} onPress={onJoin} disabled={busy} />
        <LinkButton label="Use a different code" onPress={() => setPreview(null)} />
      </View>
    );
  }

  return (
    <>
      <FormNotice message={notice} />
      <TextInput
        accessibilityLabel="Shop code"
        value={code}
        onChangeText={(t) => {
          setCode(t.toUpperCase());
          setError(null);
        }}
        autoCapitalize="characters"
        autoCorrect={false}
        placeholder="ABCD 2345"
        placeholderTextColor={colors.borderStrong}
        maxLength={12}
        style={styles.code}
      />
      <FormError message={error} />
      <CTAButton label={busy ? 'Checking…' : 'Find shop'} onPress={onCheck} disabled={busy || cleanCode(code).length === 0} />
    </>
  );
}

const styles = StyleSheet.create({
  card: {
    gap: spacing.md,
    padding: spacing.lg,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: radius.lg,
    backgroundColor: colors.surfacePrimary,
  },
  avatar: {
    width: 48,
    height: 48,
    borderRadius: 14,
    backgroundColor: colors.brandPrimary,
    alignItems: 'center',
    justifyContent: 'center',
  },
  bizIcon: {
    width: 48,
    height: 48,
    borderRadius: 14,
    backgroundColor: colors.accentSoft,
    alignItems: 'center',
    justifyContent: 'center',
  },
  bizRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  code: {
    minHeight: 60,
    borderWidth: 1.5,
    borderColor: colors.borderStrong,
    borderRadius: radius.md,
    textAlign: 'center',
    fontSize: 24,
    fontWeight: '700',
    letterSpacing: 4,
    color: colors.textPrimary,
  },
});

import { router } from 'expo-router';
import { useState } from 'react';
import { Alert, StyleSheet, Text, View } from 'react-native';

import { ChoiceField, FormError, FormNotice, FormScreen, LinkButton, TextField } from '@/components/form';
import { Body, CTAButton, H1, SecondaryButton, SectionTitle } from '@/components/ui';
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
  const { profile, invites, joinRequests, shops, workplaces, signOut } = useAuth();
  const linked = shops.length + workplaces.length > 0;

  return (
    <FormScreen>
      {!linked && (
        <>
          <H1>Welcome{profile?.full_name ? `, ${profile.full_name.split(' ')[0]}` : ''}</H1>
          <Body muted>
            Shops on Digitell add their customers themselves. When a shop invites you, it shows up here. You can also type the code a
            shop gave you.
          </Body>
        </>
      )}

      {invites.length > 0 && <SectionTitle>Invites for you</SectionTitle>}
      {invites.map((i) => (
        <InviteCard key={i.id} invite={i} />
      ))}

      <SectionTitle>Have a code from a shop?</SectionTitle>
      <JoinWithCode />

      {joinRequests.length > 0 && <SectionTitle>Waiting for approval</SectionTitle>}
      {joinRequests.map((j) => (
        <View key={j.id} style={styles.card}>
          <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>{j.businessName}</Text>
          <Text style={[type.caption, { color: colors.textSecondary }]}>
            You asked to join. The shop will let you in soon; this page updates when it does.
          </Text>
        </View>
      ))}

      <SectionTitle>Run a shop or business?</SectionTitle>
      <Body muted>Put your catalogue on Digitell, invite your customers and take enquiries and orders in one place.</Body>
      <SecondaryButton label="Register your business" onPress={() => router.push('/business-register')} />

      {!linked && (
        <>
          <View style={{ flex: 1 }} />
          <Body muted>
            Signed in as {profile?.phone || profile?.email}. Invites are matched to this number or email, so sign in with the one the
            shop has.
          </Body>
          <LinkButton label="Sign out" onPress={signOut} />
        </>
      )}
    </FormScreen>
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
  return (
    <View style={styles.card}>
      <Text style={[type.h3, { color: colors.textPrimary }]}>{invite.businessName}</Text>
      <Text style={[type.body, { color: colors.textSecondary }]}>
        {staff
          ? `Invites you to join their team (${invite.roles.map((r) => ROLE_LABEL[r]).join(', ')}).`
          : 'Invites you to see their catalogue, ask for quotations and order.'}
        {invite.invitedByName ? ` Sent by ${invite.invitedByName}.` : ''}
      </Text>
      <FormError message={error} />
      <CTAButton label={busy ? 'Joining…' : staff ? 'Join the team' : 'Accept'} onPress={() => accept(null)} disabled={busy} />
      {!staff &&
        buyingAs.map((b) => (
          <SecondaryButton key={b.businessId} label={`Accept for ${b.name}`} onPress={() => !busy && accept(b.businessId)} />
        ))}
      <LinkButton label="Decline" onPress={decline} />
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
      <TextField
        label="Shop code"
        value={code}
        onChangeText={setCode}
        autoCapitalize="characters"
        autoCorrect={false}
        placeholder="ABCD 2345"
        maxLength={12}
      />
      <FormError message={error} />
      <CTAButton label={busy ? 'Checking…' : 'Continue'} onPress={onCheck} disabled={busy} />
    </>
  );
}

const styles = StyleSheet.create({
  card: {
    gap: spacing.sm,
    padding: spacing.lg,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: radius.lg,
    backgroundColor: colors.surfacePrimary,
  },
});

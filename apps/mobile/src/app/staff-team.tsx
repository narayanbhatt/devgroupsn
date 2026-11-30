import { useEffect, useState } from 'react';
import { Alert, Pressable, StyleSheet, Text, View } from 'react-native';

import { FormError, FormNotice, FormScreen, LinkButton, TextField } from '@/components/form';
import { Body, CTAButton, SectionTitle } from '@/components/ui';
import {
  inviteStaff,
  listMembers,
  listStaffInvites,
  removeMember,
  revokeInvite,
  setMemberRoles,
  type Member,
  type StaffInvite,
} from '@/data/business';
import { ROLE_LABEL, useAuth, type StaffRole } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { isEmail, isIndianMobile } from '@/lib/validation';
import { colors, minTouch, radius, spacing, type } from '@/theme/tokens';

const ROLE_HINT: Record<StaffRole, string> = {
  admin: 'Everything, including the team',
  catalog_admin: 'Products, prices and photos',
  order_manager: 'Enquiries, quotations and orders',
  project_manager: 'Delivery and installation',
  finance: 'Payments',
  support_agent: 'Customers and chat',
  purchaser: 'Buys from other shops for this business',
};
const ROLES = Object.keys(ROLE_LABEL) as StaffRole[];

/** The owner and admins invite staff and choose what each person can do. */
export default function StaffTeamScreen() {
  const { workplace, profile } = useAuth();
  const businessId = workplace?.businessId ?? '';
  const [members, setMembers] = useState<Member[]>([]);
  const [invites, setInvites] = useState<StaffInvite[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [version, setVersion] = useState(0);
  const reload = () => setVersion((v) => v + 1);

  useEffect(() => {
    Promise.all([listMembers(businessId), listStaffInvites(businessId)])
      .then(([m, i]) => {
        setMembers(m);
        setInvites(i);
      })
      .catch((e: Error) => setError(e.message));
  }, [businessId, version]);

  return (
    <FormScreen>
      <SectionTitle>Team</SectionTitle>
      <FormError message={error} />
      {members.map((m) => (
        <MemberCard key={m.userId} businessId={businessId} member={m} isMe={m.userId === profile?.id} onChange={reload} />
      ))}
      {invites.length > 0 && <SectionTitle>Invited</SectionTitle>}
      {invites.map((i) => (
        <View key={i.id} style={styles.card}>
          <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>{i.name || i.phone || i.email}</Text>
          <Text style={[type.caption, { color: colors.textSecondary }]}>
            {i.phone} · {i.roles.map((r) => ROLE_LABEL[r]).join(', ')}
          </Text>
          <LinkButton
            label="Cancel invite"
            onPress={() =>
              revokeInvite(i.id)
                .then(reload)
                .catch((e: Error) => setError(e.message))
            }
          />
        </View>
      ))}
      <InviteForm businessId={businessId} onDone={reload} />
    </FormScreen>
  );
}

function RolePicker({ value, onChange }: { value: StaffRole[]; onChange: (r: StaffRole[]) => void }) {
  return (
    <View style={{ gap: spacing.xs }}>
      {ROLES.map((r) => {
        const on = value.includes(r);
        return (
          <Pressable
            key={r}
            accessibilityRole="checkbox"
            accessibilityState={{ checked: on }}
            onPress={() => onChange(on ? value.filter((x) => x !== r) : [...value, r])}
            style={[styles.role, on && styles.roleOn]}>
            <View style={{ flex: 1 }}>
              <Text style={[type.body, { color: colors.textPrimary, fontWeight: on ? '700' : '400' }]}>{ROLE_LABEL[r]}</Text>
              <Text style={[type.caption, { color: colors.textSecondary }]}>{ROLE_HINT[r]}</Text>
            </View>
            <Text style={[type.h3, { color: on ? colors.brandSecondary : colors.border }]}>{on ? '✓' : '○'}</Text>
          </Pressable>
        );
      })}
    </View>
  );
}

function MemberCard({ businessId, member, isMe, onChange }: { businessId: string; member: Member; isMe: boolean; onChange: () => void }) {
  const [editing, setEditing] = useState(false);
  const [roles, setRoles] = useState(member.roles);
  const [error, setError] = useState<string | null>(null);

  async function onSave() {
    if (roles.length === 0) return setError('Choose at least one role, or remove them from the team.');
    try {
      await setMemberRoles(businessId, member.userId, roles);
      setEditing(false);
      onChange();
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    }
  }

  function onRemove() {
    Alert.alert('Remove from the team?', `${member.name || 'They'} will lose access to this business straight away.`, [
      { text: 'Cancel', style: 'cancel' },
      {
        text: 'Remove',
        style: 'destructive',
        onPress: () =>
          removeMember(businessId, member.userId)
            .then(onChange)
            .catch((e: Error) => setError(e.message)),
      },
    ]);
  }

  return (
    <View style={styles.card}>
      <Text style={[type.body, { color: colors.textPrimary, fontWeight: '600' }]}>
        {member.name || member.phone || member.email}
        {isMe ? ' (you)' : ''}
      </Text>
      <Text style={[type.caption, { color: colors.textSecondary }]}>
        {[member.phone, member.email].filter(Boolean).join(' · ')}
      </Text>
      {!editing && <Body muted>{member.roles.map((r) => ROLE_LABEL[r]).join(', ')}</Body>}
      {editing && <RolePicker value={roles} onChange={setRoles} />}
      <FormError message={error} />
      {!isMe && (
        <View style={{ flexDirection: 'row', gap: spacing.lg }}>
          {editing ? <LinkButton label="Save roles" onPress={onSave} /> : <LinkButton label="Change roles" onPress={() => setEditing(true)} />}
          <LinkButton label="Remove" onPress={onRemove} />
        </View>
      )}
    </View>
  );
}

function InviteForm({ businessId, onDone }: { businessId: string; onDone: () => void }) {
  const [phone, setPhone] = useState('');
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [roles, setRoles] = useState<StaffRole[]>(['order_manager']);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function onInvite() {
    if (!phone.trim() && !email.trim()) return setError('Enter their mobile number or email.');
    if (phone.trim() && !isIndianMobile(phone)) return setError('Enter a 10-digit mobile number.');
    if (email.trim() && !isEmail(email)) return setError('Check the email address.');
    if (roles.length === 0) return setError('Choose at least one role.');
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await inviteStaff(businessId, phone, email, name, roles);
      setNotice(`Invite sent. ${name.trim() || 'They'} join when they sign in with ${phone.trim() || email.trim()}.`);
      setPhone('');
      setEmail('');
      setName('');
      onDone();
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <SectionTitle>Invite someone to the team</SectionTitle>
      <TextField label="Mobile number" value={phone} onChangeText={setPhone} keyboardType="phone-pad" maxLength={14} />
      <TextField label="Or email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" />
      <TextField label="Name" value={name} onChangeText={setName} maxLength={200} />
      <RolePicker value={roles} onChange={setRoles} />
      <FormError message={error} />
      <FormNotice message={notice} />
      <CTAButton label={busy ? 'Sending…' : 'Send invite'} onPress={onInvite} disabled={busy} />
    </>
  );
}

const styles = StyleSheet.create({
  card: {
    gap: spacing.xs,
    padding: spacing.md,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: radius.md,
    backgroundColor: colors.surfacePrimary,
  },
  role: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    minHeight: minTouch,
    padding: spacing.sm,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: radius.sm,
    backgroundColor: colors.surfacePrimary,
  },
  roleOn: { borderColor: colors.brandSecondary },
});

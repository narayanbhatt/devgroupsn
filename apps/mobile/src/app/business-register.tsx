import { router } from 'expo-router';
import { useState } from 'react';
import { Switch, Text, View } from 'react-native';

import { ChoiceField, FormError, FormScreen, LinkButton, TextField } from '@/components/form';
import { CTAButton, PageHeading, StepProgress } from '@/components/ui';
import { applyForBusiness, type BusinessApplication } from '@/data/business';
import { useAuth } from '@/lib/auth';
import { friendlyError } from '@/lib/errors';
import { isGstin, isIndianMobile, isPincode } from '@/lib/validation';
import { colors, spacing, type } from '@/theme/tokens';

/**
 * Register a business on Digitell. Only the name is required to start; Digitell checks
 * each new business before its customers can join. A customer who registers their own
 * business can keep buying from their shops as that business.
 */
export default function BusinessRegisterScreen() {
  const { profile, shops, refreshProfile, chooseWorkplace, setStaffView } = useAuth();
  const ownShops = shops.filter((s) => !s.asBusinessId);
  const [f, setF] = useState<BusinessApplication>({
    name: '',
    category: '',
    phone: profile?.phone ?? '',
    city: '',
    state: '',
    pincode: '',
    gstin: '',
    defaultLocale: profile?.locale ?? 'hi',
    bringSuppliers: true,
  });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const set = (k: keyof BusinessApplication) => (v: string) => setF((x) => ({ ...x, [k]: v }));

  const [step, setStep] = useState<1 | 2>(1);
  // Common kinds of shop as one-tap chips; "Other" opens a text box.
  const [kind, setKind] = useState<string>('');

  function onNext() {
    if (f.name.trim().length < 2) return setError('Enter the name customers know your business by.');
    if (f.pincode.trim() && !isPincode(f.pincode)) return setError('PIN code should be 6 digits.');
    setError(null);
    setStep(2);
  }

  async function onSubmit() {
    if (f.phone.trim() && !isIndianMobile(f.phone)) return setError('Enter a 10-digit mobile number.');
    if (f.gstin.trim() && !isGstin(f.gstin)) return setError('GSTIN should be 15 characters, like 09ABCDE1234F1Z5.');
    setBusy(true);
    setError(null);
    try {
      const id = await applyForBusiness({ ...f, bringSuppliers: f.bringSuppliers && ownShops.length > 0 });
      await refreshProfile();
      chooseWorkplace(id);
      setStaffView(true);
      if (router.canDismiss()) router.dismissAll();
    } catch (e) {
      setError(e instanceof Error ? e.message : friendlyError(e));
    } finally {
      setBusy(false);
    }
  }

  if (step === 1) {
    return (
      <FormScreen>
        <StepProgress step={1} of={2} />
        <PageHeading title="About your business" subtitle="Free during the pilot. You can add products right after this." />
        <FormError message={error} />
        <TextField label="Business name" value={f.name} onChangeText={set('name')} placeholder="e.g. Sharma Kirana Store" maxLength={120} />
        <ChoiceField
          label="What do you sell?"
          value={kind}
          options={KINDS.map((k) => ({ value: k, label: k }))}
          onChange={(k) => {
            setKind(k);
            setF((x) => ({ ...x, category: k === 'Other' ? '' : k }));
          }}
        />
        {kind === 'Other' && (
          <TextField label="Tell us what you sell" value={f.category} onChangeText={set('category')} placeholder="e.g. Seeds, solar, tiles" maxLength={80} />
        )}
        <View style={{ flexDirection: 'row', gap: spacing.md }}>
          <View style={{ flex: 1 }}>
            <TextField label="Town or city" value={f.city} onChangeText={set('city')} />
          </View>
          <View style={{ flex: 1 }}>
            <TextField label="PIN code" value={f.pincode} onChangeText={set('pincode')} keyboardType="number-pad" maxLength={6} />
          </View>
        </View>
        <View style={{ flex: 1 }} />
        <CTAButton label="Continue" onPress={onNext} />
      </FormScreen>
    );
  }

  return (
    <FormScreen>
      <StepProgress step={2} of={2} />
      <PageHeading title="A few more details" subtitle="All optional. You can add or change these later in More." />
      <TextField label="Business mobile number" prefix="+91" value={f.phone} onChangeText={set('phone')} keyboardType="phone-pad" maxLength={14} />
      <TextField label="State" value={f.state} onChangeText={set('state')} />
      <TextField label="GSTIN (if registered)" value={f.gstin} onChangeText={set('gstin')} autoCapitalize="characters" maxLength={15} />
      <ChoiceField
        label="Catalogue language customers see first"
        value={f.defaultLocale}
        options={[
          { value: 'hi', label: 'हिन्दी' },
          { value: 'en', label: 'English' },
        ]}
        onChange={(v) => setF((x) => ({ ...x, defaultLocale: v }))}
      />
      {ownShops.length > 0 && (
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md }}>
          <View style={{ flex: 1 }}>
            <Text style={[type.body, { color: colors.textPrimary }]}>Keep buying from my shops as this business</Text>
            <Text style={[type.caption, { color: colors.textSecondary }]}>{ownShops.map((s) => s.name).join(', ')}</Text>
          </View>
          <Switch
            accessibilityLabel="Keep buying from my shops as this business"
            value={f.bringSuppliers}
            onValueChange={(v) => setF((x) => ({ ...x, bringSuppliers: v }))}
            trackColor={{ true: colors.brandPrimary }}
          />
        </View>
      )}
      <FormError message={error} />
      <View style={{ flex: 1 }} />
      <CTAButton label={busy ? 'Sending…' : 'Finish and send for approval'} onPress={onSubmit} disabled={busy} />
      <LinkButton label="Back" onPress={() => setStep(1)} />
    </FormScreen>
  );
}

const KINDS = ['Hardware', 'Electricals', 'Building material', 'Farm inputs', 'Services', 'Other'];

import { router } from 'expo-router';
import { useState } from 'react';
import { Switch, Text, View } from 'react-native';

import { ChoiceField, FormError, FormScreen, TextField } from '@/components/form';
import { Body, CTAButton, H1 } from '@/components/ui';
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

  async function onSubmit() {
    if (f.name.trim().length < 2) return setError('Enter the name customers know your business by.');
    if (f.phone.trim() && !isIndianMobile(f.phone)) return setError('Enter a 10-digit mobile number.');
    if (f.pincode.trim() && !isPincode(f.pincode)) return setError('PIN code should be 6 digits.');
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

  return (
    <FormScreen>
      <H1>Register your business</H1>
      <Body muted>
        Free while Digitell is in pilot. Start adding your products straight away; customers can join after Digitell approves your
        business.
      </Body>
      <TextField label="Business name *" value={f.name} onChangeText={set('name')} placeholder="e.g. Sharma Kirana Store" maxLength={120} />
      <TextField label="What do you sell?" value={f.category} onChangeText={set('category')} placeholder="e.g. Hardware, seeds, solar" maxLength={80} />
      <TextField label="Business mobile number" value={f.phone} onChangeText={set('phone')} keyboardType="phone-pad" maxLength={14} />
      <TextField label="Town or city" value={f.city} onChangeText={set('city')} />
      <TextField label="State" value={f.state} onChangeText={set('state')} />
      <TextField label="PIN code" value={f.pincode} onChangeText={set('pincode')} keyboardType="number-pad" maxLength={6} />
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
            trackColor={{ true: colors.brandSecondary }}
          />
        </View>
      )}
      <FormError message={error} />
      <CTAButton label={busy ? 'Sending…' : 'Send for approval'} onPress={onSubmit} disabled={busy} />
    </FormScreen>
  );
}

import { router, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Text, View } from 'react-native';

import { FormError, FormScreen, LinkButton, TextField } from '@/components/form';
import { CTAButton, PageHeading, StepProgress } from '@/components/ui';
import { friendlyError } from '@/lib/errors';
import { authRedirectUrl } from '@/lib/auth-link';
import { supabase } from '@/lib/supabase';
import { isEmail, isIndianMobile, passwordProblem } from '@/lib/validation';
import { colors, type } from '@/theme/tokens';

/**
 * Step 1 of sign-up. Four fields and nothing else: the mobile number is required because
 * shops invite customers by it. Whether they buy or sell (chosen on the welcome screen)
 * is kept with the account, so the first screen after sign-in fits them.
 */
export default function RegisterScreen() {
  const { intent } = useLocalSearchParams<{ intent?: 'buy' | 'sell' }>();
  const seller = intent === 'sell';
  const [name, setName] = useState('');
  const [phone, setPhone] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function onRegister() {
    const next: Record<string, string> = {};
    if (!name.trim()) next.name = 'Enter your name.';
    if (!isIndianMobile(phone)) next.phone = 'Enter your 10-digit mobile number.';
    if (!isEmail(email)) next.email = 'Enter a valid email address.';
    const pw = passwordProblem(password);
    if (pw) next.password = pw;
    setErrors(next);
    if (Object.keys(next).length) return;

    setBusy(true);
    setFormError(null);
    const { data, error } = await supabase!.auth.signUp({
      email: email.trim(),
      password,
      options: {
        data: {
          full_name: name.trim(),
          phone: phone.trim(),
          customer_type: seller ? 'business' : 'individual',
          signup_intent: seller ? 'sell' : 'buy',
        },
        // Tapping the link in the email opens the app and signs in.
        emailRedirectTo: authRedirectUrl(),
      },
    });
    setBusy(false);
    if (error) return setFormError(friendlyError(error));
    // With email confirmation on (recommended), Supabase emails a link (and a code).
    if (!data.session) router.push({ pathname: '/verify', params: { email: email.trim(), kind: 'signup' } });
  }

  return (
    <FormScreen>
      <StepProgress step={1} of={2} />
      <PageHeading
        title="Create your account"
        subtitle={
          seller
            ? 'Takes a minute. Next, you’ll set up your business.'
            : 'Takes a minute. Shops that invited you appear as soon as you’re in.'
        }
      />
      <FormError message={formError} />
      <TextField label="Your name" value={name} onChangeText={setName} autoComplete="name" error={errors.name} />
      <TextField
        label="Mobile number"
        prefix="+91"
        value={phone}
        onChangeText={setPhone}
        keyboardType="phone-pad"
        autoComplete="tel"
        maxLength={14}
        error={errors.phone}
        hint={seller ? 'Customers and Digitell can reach you on it.' : 'Use the number your shop has. Your invite is matched to it.'}
      />
      <TextField
        label="Email"
        value={email}
        onChangeText={setEmail}
        autoCapitalize="none"
        autoComplete="email"
        keyboardType="email-address"
        error={errors.email}
        hint="We send a link here to confirm it’s you."
      />
      <TextField
        label="Password"
        value={password}
        onChangeText={setPassword}
        secureTextEntry
        autoComplete="new-password"
        error={errors.password}
        hint="At least 8 characters."
      />
      <View style={{ flex: 1 }} />
      <Text style={[type.caption, { color: colors.textSecondary, textAlign: 'center' }]}>
        By continuing you agree to Digitell’s Terms and Privacy Policy.
      </Text>
      <CTAButton label={busy ? 'Creating account…' : 'Continue'} onPress={onRegister} disabled={busy} />
      <LinkButton label="Already have an account? Sign in" onPress={() => router.replace('/sign-in')} />
    </FormScreen>
  );
}

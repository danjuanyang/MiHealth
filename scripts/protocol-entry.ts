/**
 * Bridge entry for the native iOS JavaScriptCore runtime.
 * All Xiaomi Passport / Mi Fitness protocol logic is imported verbatim from
 * miband-pulse v0.2.7 (packages/core/src), with ZERO rewrites.
 *
 * Swift injects `globalThis.__miTransport` implementing MiHttpTransport.request(req),
 * `globalThis.crypto.getRandomValues`, and `setTimeout`/`clearTimeout` before this bundle.
 * Swift calls `globalThis.__miCall(method, argsJson, callback)`; callback receives
 * (errorMessage: string | null, resultJson: string | null).
 */
import type { MiHttpTransport, MiHttpRequest, MiHttpResponse } from '../../参考项目/miband-pulse/packages/core/src/miclient/http.js';
import type { MiCredentials } from '../../参考项目/miband-pulse/packages/core/src/miclient/types.js';
import { loginWithPassword } from '../../参考项目/miband-pulse/packages/core/src/miclient/auth/passport.js';
import { sendEmailOtp, verifyEmailOtp } from '../../参考项目/miband-pulse/packages/core/src/miclient/auth/otp.js';
import { refreshSession } from '../../参考项目/miband-pulse/packages/core/src/miclient/auth/sts.js';
import { discoverRegion } from '../../参考项目/miband-pulse/packages/core/src/miclient/auth/region.js';
import { cancelAuthChallenge, defaultAuthChallengeStore } from '../../参考项目/miband-pulse/packages/core/src/miclient/auth/challengeStore.js';
import { pullMiFitnessWithAutoRefresh } from '../../参考项目/miband-pulse/packages/core/src/sync/engine.js';

type SwiftTransport = { request(req: MiHttpRequest): Promise<MiHttpResponse> };

function transport(): MiHttpTransport {
  const swift = (globalThis as any).__miTransport as SwiftTransport | undefined;
  if (!swift || typeof swift.request !== 'function') {
    throw new Error('__miTransport was not injected by Swift');
  }
  return { request: (req) => swift.request(req) };
}

function sessionDiag(challengeId: string): string {
  const s = defaultAuthChallengeStore.get(challengeId);
  if (!s) return 'session=GONE(TTL 15min or evicted, re-login needed)';
  return [
    'warmed=' + String(Boolean(s.sessionWarmed)),
    'ctx=' + (s.identityContext ? 'ok' : 'MISSING'),
    'identitySession=' + (s.jar.find('identity_session') ? 'yes' : 'no'),
    'ick=' + (s.jar.find('ick') ? 'yes' : 'no'),
    'ticketSent=' + String(Boolean(s.ticketSent)),
    'sendCount=' + String(s.otpSendCount ?? 0),
    'flags=[' + (s.availableFlags ?? []).join(',') + ']',
    'active=' + String(s.activeFlag ?? '-'),
    'target=' + String(s.maskedTarget ?? '-'),
  ].join(' ');
}

async function dispatch(method: string, args: Record<string, any>): Promise<unknown> {
  const t = transport();
  switch (method) {
    case 'login': {
      // Keep exact original argument order; transport is the 5th parameter.
      const captcha = args.captcha && args.captcha.challengeId
        ? { challengeId: String(args.captcha.challengeId), code: String(args.captcha.code ?? '') }
        : undefined;
      return await loginWithPassword(
        String(args.account ?? ''),
        String(args.password ?? ''),
        args.deviceId ? String(args.deviceId) : undefined,
        captcha,
        t,
      );
    }
    case 'sendOtp': {
      const id = String(args.challengeId ?? '');
      try {
        return await sendEmailOtp(id, t, {
          channel: args.channel,
          captchaCode: args.captchaCode ? String(args.captchaCode) : undefined,
          allowChannelFallback: args.allowChannelFallback !== false,
        });
      } catch (err: any) {
        // Attach OTP-session state so the on-device error message alone is
        // enough to diagnose "非法请求" / captcha loops without CI access.
        throw new Error(String(err?.message ?? err) + ' [otp-session: ' + sessionDiag(id) + ']');
      }
    }
    case 'verifyOtp': {
      const id = String(args.challengeId ?? '');
      try {
        return await verifyEmailOtp(id, String(args.code ?? ''), t);
      } catch (err: any) {
        throw new Error(String(err?.message ?? err) + ' [otp-session: ' + sessionDiag(id) + ']');
      }
    }
    case 'cancelChallenge': {
      cancelAuthChallenge(String(args.challengeId ?? ''));
      return { ok: true };
    }
    case 'refreshSession': {
      return await refreshSession(args.credentials as MiCredentials, t);
    }
    case 'discoverRegion': {
      return await discoverRegion(args.credentials as MiCredentials, t);
    }
    case 'pull': {
      // Use the exact orchestration the original mobile app uses (mobileSync.ts:455):
      // pull → on MiAuthExpiredError refresh via passToken → retry; on zero records →
      // discoverRegion → retry. Returns { batch, credentials, credentialsUpdated }.
      return await pullMiFitnessWithAutoRefresh(
        args.credentials as MiCredentials,
        Number(args.days ?? 60),
        String(args.timeZone ?? 'Asia/Shanghai'),
        t,
        {
          sinceSec: typeof args.sinceSec === 'number' ? args.sinceSec : undefined,
          lastHrDataSec: typeof args.lastHrDataSec === 'number' ? args.lastHrDataSec : undefined,
          knownDeviceModel: args.knownDeviceModel ?? null,
        },
      );
    }
    default:
      throw new Error(`Unknown __miCall method: ${method}`);
  }
}

(globalThis as any).__miCall = async function (
  method: string,
  argsJson: string | null | undefined,
  callback: (error: string | null, resultJson: string | null) => void,
): Promise<void> {
  try {
    const args = argsJson ? JSON.parse(argsJson) : {};
    const result = await dispatch(String(method), args);
    callback(null, JSON.stringify(result === undefined ? null : result));
  } catch (err: any) {
    callback(String(err?.message ?? err), null);
  }
};

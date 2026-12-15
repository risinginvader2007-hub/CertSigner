// Which CertSigner build fits the iPhone that opened the page.

/// First iOS version the current release runs on.
export const MINIMUM_IOS = 26;
/// The last build for earlier versions (iOS 16 and later), kept beside the current one.
export const LEGACY_BUILD = 118;

/// iOS major version, or null when the browser doesn't say. Safari reports it as "Version/27.0";
/// its "CPU iPhone OS" number stays at 18_x from iOS 26 on, so 18 from that number alone is unknown.
export function iosMajor(userAgent) {
  if (!/iPhone|iPad|iPod/.test(userAgent)) return null;
  const safari = /Version\/(\d+)/.exec(userAgent);
  if (safari && !/CriOS|FxiOS|EdgiOS/.test(userAgent)) return Number(safari[1]);
  const system = /OS (\d+)_/.exec(userAgent);
  if (!system) return null;
  const major = Number(system[1]);
  return major === 18 ? null : major;
}

/// "legacy" or "current" when the version is known. An iPhone that doesn't say gets "ask": iOS refuses
/// the wrong build only after signing, so the page asks instead of guessing. Computers get the current
/// release; the page says what it needs and can switch.
export function pickRelease(userAgent) {
  if (!/iPhone|iPad|iPod/.test(userAgent)) return 'current';
  const major = iosMajor(userAgent);
  if (major === null) return 'ask';
  return major < MINIMUM_IOS ? 'legacy' : 'current';
}

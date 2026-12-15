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

/// "legacy" only when the phone is known to be too old; everything else gets the current release.
export function pickRelease(userAgent) {
  const major = iosMajor(userAgent);
  return major !== null && major < MINIMUM_IOS ? 'legacy' : 'current';
}

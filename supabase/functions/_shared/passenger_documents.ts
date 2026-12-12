export const MAX_PASSENGER_DOCUMENT_BYTES = 10 * 1024 * 1024;

export type PassengerDocumentMime =
  | "image/jpeg"
  | "image/png"
  | "image/webp"
  | "application/pdf";

export function isPassengerDocumentObjectKey(
  path: string,
  userId: string,
  verificationId: string,
  documentType: string,
): boolean {
  const parts = path.split("/");
  return parts.length === 5 &&
    parts[0] === userId &&
    parts[1] === verificationId &&
    parts[2] === "passenger" &&
    parts[3] === documentType &&
    /^[a-z][a-z0-9_]{1,63}$/.test(parts[3]) &&
    /^[A-Za-z0-9._-]{1,128}$/.test(parts[4]) &&
    !parts[4].includes("..");
}

export function isPassengerDocumentUploadKey(
  path: string,
  userId: string,
  verificationId: string,
  documentType: string,
): boolean {
  return isPassengerDocumentObjectKey(
    path,
    userId,
    verificationId,
    documentType,
  ) &&
    !path.split("/")[4].startsWith("validated-");
}

export function detectPassengerDocumentMime(
  bytes: Uint8Array,
): PassengerDocumentMime | null {
  if (
    bytes.length >= 3 &&
    bytes[0] === 0xff &&
    bytes[1] === 0xd8 &&
    bytes[2] === 0xff
  ) {
    return "image/jpeg";
  }

  if (
    bytes.length >= 8 &&
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47 &&
    bytes[4] === 0x0d &&
    bytes[5] === 0x0a &&
    bytes[6] === 0x1a &&
    bytes[7] === 0x0a
  ) {
    return "image/png";
  }

  if (
    bytes.length >= 12 &&
    String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
    String.fromCharCode(...bytes.slice(8, 12)) === "WEBP"
  ) {
    return "image/webp";
  }

  if (
    bytes.length >= 5 &&
    String.fromCharCode(...bytes.slice(0, 5)) === "%PDF-"
  ) {
    return "application/pdf";
  }

  return null;
}

export function sha256Hex(bytes: Uint8Array): Promise<string> {
  const bufferCopy = new Uint8Array(bytes);
  return crypto.subtle.digest("SHA-256", bufferCopy).then((digest) =>
    Array.from(
      new Uint8Array(digest),
      (byte) => byte.toString(16).padStart(2, "0"),
    ).join("")
  );
}

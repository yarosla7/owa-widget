// Offline signing only. The release key never goes into the application bundle.
import {
  createHash,
  createPrivateKey,
  createPublicKey,
  sign,
  verify,
} from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { basename } from "node:path";

const [tag, ...files] = process.argv.slice(2);
const version =
  /^(macos-)?v((?:0|[1-9]\d{0,5})\.(?:0|[1-9]\d{0,5})\.(?:0|[1-9]\d{0,5}))$/.exec(
    tag ?? "",
  );
if (!version || !files.length)
  throw Error("Expected stable tag and installer paths");
const key = createPrivateKey({
  key: Buffer.from(process.env.OWA_UPDATE_PRIVATE_KEY || "", "base64"),
  format: "der",
  type: "pkcs8",
});
const pub = createPublicKey(key);
if (
  key.asymmetricKeyType !== "ed25519" ||
  pub
    .export({ format: "der", type: "spki" })
    .subarray(-32)
    .toString("base64") !== process.env.OWA_UPDATE_PUBLIC_KEY
)
  throw Error("Signing key does not match the application pin");
for (const file of files) {
  const name = basename(file);
  if (
    version[1]
      ? name !== "OWAWidget-v" + version[2] + "-macos.zip"
      : !/^OWA-Widget-Setup-(x64|arm64)\.exe$/.test(name)
  )
    throw Error("Invalid platform or installer name");
  const bytes = readFileSync(file);
  if (!bytes.length || bytes.length > (version[1] ? 100_000_000 : 300_000_000))
    throw Error("Unsupported package size");
  const hash = createHash("sha256").update(bytes).digest("hex");
  const payload = Buffer.from(
    ["yarosla7/owa-widget", tag, name, hash, ""].join("\n"),
  );
  const signature = sign(null, payload, key);
  if (!verify(null, payload, pub, signature))
    throw Error("Signature verification failed");
  writeFileSync(file + ".sig", signature, { flag: "wx" });
}

// Only the signing host invokes this configuration, once per architecture.
const { OWA_SIGNER, OWA_TSA, OWA_ARCH } = process.env;
if (!/^[0-9A-F]{40}$/.test(OWA_SIGNER ?? ''))
    throw new Error('Expected the approved Code Signing certificate thumbprint');
if (!['x64', 'arm64'].includes(OWA_ARCH)) throw new Error('Expected x64 or arm64');
const tsa = new URL(OWA_TSA);
if (tsa.protocol !== 'https:' || tsa.username || tsa.password || tsa.search || tsa.hash) {
    throw new Error('Use an approved HTTPS RFC 3161 endpoint without credentials');
}
module.exports = {
    extends: OWA_ARCH === 'arm64' ? 'electron-builder.arm64.yml' : 'electron-builder.yml',
    directories: { output: 'release/signing/' + OWA_ARCH },
    forceCodeSigning: true,
    win: {
        signtoolOptions: {
            certificateSha1: OWA_SIGNER,
            signingHashAlgorithms: ['sha256'],
            rfc3161TimeStampServer: tsa.href,
        },
    },
};

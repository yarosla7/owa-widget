// Configuration smoke tests only. No signing credentials, network or Windows machine needed.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { getConfig, validateConfiguration } = require('app-builder-lib/out/util/config/config');
const { DebugLogger } = require('builder-util');

const env = { OWA_SIGNER: 'A'.repeat(40), OWA_TSA: 'https://timestamp.invalid/', OWA_ARCH: 'x64' };
const file = 'electron-builder.signed.cjs';

async function main() {
    if (process.argv[2] === 'inspect') {
        const c = await getConfig(process.cwd(), file, null);
        await validateConfiguration(c, new DebugLogger(false));
        const arm = process.env.OWA_ARCH === 'arm64';
        assert.equal(c.forceCodeSigning, true);
        assert.equal(c.win.signtoolOptions.certificateSha1, env.OWA_SIGNER);
        assert.deepEqual(c.win.signtoolOptions.signingHashAlgorithms, ['sha256']);
        assert.equal(c.win.signtoolOptions.rfc3161TimeStampServer, env.OWA_TSA);
        assert.equal(c.win.requestedExecutionLevel, 'asInvoker');
        assert.deepEqual(c.win.signExts, ['!owa-widget-mcp.exe']);
        assert.equal(c.nsis.perMachine, false);
        assert.equal(c.nsis.include, undefined);
        assert.equal(c.extraResources, undefined);
        assert.deepEqual(c.win.extraResources, [
            {
                from: 'dist/mcp-standalone/${arch}',
                to: 'mcp',
                filter: ['owa-widget-mcp.exe', 'NODE-LICENSE.txt'],
            },
        ]);
        assert.equal(
            c.nsis.artifactName,
            arm ? 'OWA-Widget-Setup-${version}-arm64.${ext}' : 'OWA-Widget-Setup-${version}.${ext}',
        );
        assert.equal(c.electronFuses.enableEmbeddedAsarIntegrityValidation, true);
        assert.equal(c.directories.output, 'release/signing/' + process.env.OWA_ARCH);
        return;
    }
    const inspect = (changes) =>
        execFileSync(process.execPath, [__filename, 'inspect'], {
            env: { ...process.env, ...env, ...changes },
            stdio: 'pipe',
        });
    for (const arch of ['x64', 'arm64']) inspect({ OWA_ARCH: arch });
    for (const changes of [
        { OWA_ARCH: 'ia32' },
        { OWA_SIGNER: '' },
        { OWA_TSA: 'http://timestamp.invalid/' },
        { OWA_TSA: 'https://user@timestamp.invalid/' },
    ]) {
        assert.throws(() => inspect(changes));
    }
    console.log('Both signed configurations and four invalid inputs checked.');
}

main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});

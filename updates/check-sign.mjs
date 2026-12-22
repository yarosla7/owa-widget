// Exercise the actual release signer. Only ephemeral keys and dummy bytes enter this test.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash, generateKeyPairSync, verify } from 'node:crypto';
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const { publicKey, privateKey } = generateKeyPairSync('ed25519');
const root = mkdtempSync(path.join(tmpdir(), 'owa-sign-test-'));
const script = fileURLToPath(new URL('./sign.mjs', import.meta.url));
const pin = publicKey.export({format:'der', type:'spki'}).subarray(-32).toString('base64');
const sign = (tag, name, key = pin) => spawnSync(process.execPath,[script,tag,name],{
    cwd:root, env:{OWA_UPDATE_PRIVATE_KEY:privateKey.export({format:'der',type:'pkcs8'}).toString('base64'), OWA_UPDATE_PUBLIC_KEY:key}
}).status;
try {
    for(const [tag,name] of [['v2.0.0','OWA-Widget-Setup-arm64.exe'],['v2.0.0','OWA-Widget-Setup-x64.exe'],['macos-v1.2.3','OWAWidget-v1.2.3-macos.zip']]){
        const data = Buffer.from('dummy');
        const file = path.join(root,name);
        writeFileSync(file,data);
        assert.equal(sign(tag,name,'invalid'),1);
        assert.equal(sign(tag+'-beta',name),1);
        assert.equal(sign(tag,name),0);
        const hash = createHash('sha256').update(data).digest('hex');
        const sig = readFileSync(file+'.sig');
        const msg = Buffer.from(['yarosla7/owa-widget',tag,name,hash,''].join('\n'));
        assert.equal(verify(null,msg,publicKey,sig),true);
        assert.equal(verify(null,Buffer.from(msg.toString().replace(tag,'v99.0.0')),publicKey,sig),false);
    }
    console.log('PASS signing for three targets, invalid pin, prerelease and version replay');
} finally {rmSync(root,{recursive:true,force:true});}

// Synthetic PE headers only. Test the same gate used by both packaging paths.
const { checkPayload } = await import('./check-payload.mjs');
for (const [arch, cpu] of [['arm64', 0xaa64], ['x64', 0x8664]]) {
    const pe = Buffer.alloc(128);
    pe.writeUInt16LE(0x5a4d);
    pe.writeUInt32LE(64, 60);
    pe.writeUInt32LE(0x4550, 64);
    pe.writeUInt16LE(cpu, 68);
    pe.writeUInt16LE(0x20b, 88);
    checkPayload(pe, arch, '1.10.2', '1.10.2');
    assert.throws(() => checkPayload(pe, arch === 'x64' ? 'arm64' : 'x64', '1.10.2', '1.10.2'));
    assert.throws(() => checkPayload(pe, arch, '1.10.2', '1.10.1'));
    assert.throws(() => checkPayload(pe, arch, '1.10.2-rc.1', '1.10.2-rc.1'));
    assert.throws(() => checkPayload(pe.subarray(0, 84), arch, '1.10.2', '1.10.2'));
}
console.log('PASS Windows payload machine, version, invalid header and cross-architecture rejection');

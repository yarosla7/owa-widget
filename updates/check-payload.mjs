// Run on the unpacked application, never on the NSIS bootstrap.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export function checkPayload(pe, arch, version, productVersion) {
    const machine = new Map([['x64', 0x8664], ['arm64', 0xaa64]]).get(arch);
    if (!machine || !/^(?:0|[1-9]\d{0,5})(?:\.(?:0|[1-9]\d{0,5})){2}$/.test(version)
        || version !== productVersion) throw Error('Unsupported architecture or product version');
    if (pe.length < 64 || pe.readUInt16LE(0) !== 0x5a4d) throw Error('Invalid DOS header');
    const off = pe.readUInt32LE(60);
    if (off < 64 || off + 26 > pe.length || pe.readUInt32LE(off) !== 0x4550
        || pe.readUInt16LE(off + 4) !== machine || pe.readUInt16LE(off + 24) !== 0x20b)
        throw Error('Unexpected PE signature, CPU or optional header');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    const [, , file, arch, version, actual] = process.argv;
    checkPayload(readFileSync(file), arch, version, actual);
}

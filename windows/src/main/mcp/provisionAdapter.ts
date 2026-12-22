import { createHash, randomUUID } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { copyFile, link, mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';

async function digest(file: string) {
    const hash = createHash('sha256');
    for await (const chunk of createReadStream(file)) hash.update(chunk);
    return hash.digest('hex');
}

/** Some local clients resolve the adapter under userData. Never replace a
 * separately supplied executable or an adapter modified since we installed it. */
export async function provisionAdapter(source: string, directory: string) {
    const folder = path.join(directory, 'adapter');
    const installed = path.join(folder, 'owa-widget-mcp.exe');
    const marker = path.join(folder, '.bundled.json');
    const identity = path.dirname(source);
    await mkdir(folder, { recursive: true });
    const previous = await readFile(marker, 'utf8')
        .then((text) => JSON.parse(text) as { hash: string; source: string })
        .catch(() => undefined);
    const existing = await digest(installed).catch((error: NodeJS.ErrnoException) => {
        if (error.code !== 'ENOENT') throw error;
        return undefined;
    });
    if (existing && (previous?.hash !== existing || previous.source !== identity)) return;
    const hash = await digest(source);
    if (existing === hash) return;
    const staged = path.join(folder, randomUUID() + '.tmp');
    try {
        await copyFile(source, staged);
        if ((await digest(staged)) !== hash) throw new Error('Incomplete MCP adapter copy');
        if (existing) await rename(staged, installed);
        else await link(staged, installed);
        await writeFile(marker, JSON.stringify({ hash, source: identity }));
    } finally {
        await rm(staged, { force: true });
    }
}

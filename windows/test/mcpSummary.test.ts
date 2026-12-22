import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { expect, it } from 'vitest';

import { McpCatalog } from '../src/main/mcp/catalog';
import { provisionAdapter } from '../src/main/mcp/provisionAdapter';
import { MCP_SETUP_DEFAULTS } from '../src/shared/mcp';

import { event, view } from './mcpCatalogFixtures';

it('projects only permitted fields for one local day and counts beyond the display limit', () => {
    const catalog = new McpCatalog();
    const time = (h: number) => new Date(2026, 9, 16, h).toISOString();
    const events = Array.from({ length: 101 }, (_, i) =>
        event({
            start: time(9),
            end: time(10),
            id: 'secret-' + i,
            organizer: 'secret',
            bodyPreview: 'secret',
        }),
    );
    const snapshot = view({
        events: [
            ...events,
            event({ start: time(-1), end: time(0) }),
            event({ start: time(24), end: time(25) }),
        ],
    });
    const summary = (args: unknown) =>
        catalog.read('get_meeting_summary', args, snapshot, MCP_SETUP_DEFAULTS);
    const result = summary({ date: '2026-10-16' });
    expect(result).toMatchObject({
        count: 101,
        hasMore: true,
        metadata: { lastSync: '2026-10-16T07:00:00.000Z' },
    });
    expect(result.meetings).toHaveLength(100);
    expect(JSON.stringify(result)).not.toContain('secret');
    expect(JSON.stringify(result)).toContain('Planning');
    snapshot.privacyMode = true;
    expect(JSON.stringify(summary({ date: '2026-10-16' }))).not.toContain('Planning');
    for (const invalid of [{ date: '2026-02-29' }, { date: null }, { fields: ['body'] }])
        expect(() => summary(invalid)).toThrow();
});

it('updates the bundled client copy without replacing a separately managed executable', async () => {
    const folder = mkdtempSync(path.join(tmpdir(), 'owa-setup-'));
    try {
        const src = path.join(folder, 'source');
        const dest = path.join(folder, 'adapter', 'owa-widget-mcp.exe');
        writeFileSync(src, 'one');
        await provisionAdapter(src, folder);
        expect(readFileSync(dest, 'utf8')).toBe('one');
        writeFileSync(src, 'two');
        await provisionAdapter(src, folder);
        expect(readFileSync(dest, 'utf8')).toBe('two');
        writeFileSync(dest, 'external');
        await provisionAdapter(src, folder);
        expect(readFileSync(dest, 'utf8')).toBe('external');
    } finally {
        rmSync(folder, { recursive: true, force: true });
    }
});

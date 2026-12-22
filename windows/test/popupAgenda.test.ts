import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { beforeAll, expect, it } from 'vitest';

const root = fileURLToPath(new URL('..', import.meta.url));
let rendered: { normal: string; overlaps: string; cancelled: string; dense: string; empty: string };

beforeAll(async () => {
    const result = await build({
        stdin: {
            contents: `
                import { createElement } from 'react';
                import { renderToStaticMarkup } from 'react-dom/server';
                import { PopupAgenda } from './src/renderer/PopupAgenda';
                import { dict } from './src/shared/i18n';
                const day = new Date(2026, 11, 22);
                const at = (hour, minute = 0) => new Date(2026, 11, 22, hour, minute).toISOString();
                const event = (id, hour, overrides = {}) => ({
                    id, title: id, start: at(hour), end: at(hour, 30), organizer: 'Organizer',
                    isAllDay: false, isCancelled: false, isOrganizer: false,
                    responseType: 'accepted', platform: 'generic', categories: [],
                    isRecurring: false, joinUrl: 'https://meet.example.com/meeting', ...overrides,
                });
                const render = (events) => renderToStaticMarkup(createElement(PopupAgenda, {
                    events, day, now: new Date(2026, 11, 22, 10), t: dict('en'), lang: 'en',
                    noteIds: ['Upcoming'], onOpen() {}, onJoin() {}, onExpand() {},
                }));
                console.log(JSON.stringify({
                    normal: render([event('Upcoming', 11), event('Earlier', 9)]),
                    overlaps: render([
                        event('First overlap', 12, { end: at(13) }),
                        event('Second overlap', 12, { start: at(12, 15) }),
                    ]),
                    cancelled: render([
                        event('Cancelled: Removed meeting', 11),
                        event('Still happening', 11),
                        event('Declined', 12, { responseType: 'declined' }),
                        event('Unblocked', 12),
                    ]),
                    dense: render(Array.from({ length: 3000 }, (_, index) => event(
                        'Meeting ' + String(index).padStart(4, '0'), index === 2999 ? 11 : 9,
                    ))),
                    empty: render([event('All day', 0, { isAllDay: true })]),
                }));
            `,
            resolveDir: root,
            loader: 'ts',
        },
        bundle: true,
        write: false,
        platform: 'node',
        format: 'esm',
        packages: 'external',
        plugins: [
            {
                name: 'isolated-preload',
                setup(builder) {
                    builder.onLoad({ filter: /src[\\/]renderer[\\/]api\.ts$/ }, () => ({
                        contents: 'export const api = {}; export const isBrowserDemo = false;',
                        loader: 'ts',
                    }));
                },
            },
        ],
    });
    rendered = JSON.parse(
        execFileSync(process.execPath, ['--input-type=module'], {
            cwd: root,
            input: result.outputFiles[0].text,
            encoding: 'utf8',
        }),
    );
});

it('keeps earlier meetings in a closed disclosure and exposes the next meeting and its actions', () => {
    expect(rendered.normal).toContain('<details class="agenda-past">');
    expect(rendered.normal).toContain('Earlier today');
    expect(rendered.normal).toContain('aria-label="Upcoming, 11:00–11:30"');
    expect(rendered.normal).toContain('aria-label="Join · meet.example.com: Upcoming"');
    expect(rendered.normal).toContain('aria-label="Has a note"');
    expect(rendered.normal).not.toContain('meeting-pages');
});

it('marks real overlaps while cancelled and declined meetings do not create false conflicts', () => {
    expect(rendered.overlaps.match(/class="agenda-conflict"/g)).toHaveLength(2);
    expect(rendered.cancelled).not.toContain('agenda-conflict');
    expect(rendered.cancelled).toContain('class="agenda-meeting cancelled"');
    expect(rendered.cancelled).not.toContain(
        'aria-label="Join · meet.example.com: Removed meeting"',
    );
    expect(rendered.cancelled).toContain('class="agenda-meeting declined"');
});

it('opens the page containing the next meeting and bounds rendering without dropping navigation', () => {
    expect(rendered.dense.match(/role="listitem"/g)).toHaveLength(50);
    expect(rendered.dense).toContain('Meeting 2999');
    expect(rendered.dense).not.toContain('Meeting 0000');
    expect(rendered.dense).toContain('meeting-pages');
    expect(rendered.dense).not.toContain('No more meetings today');
});

it('handles a day with no timed meetings', () => {
    expect(rendered.empty).toContain('agenda-empty');
    expect(rendered.empty).not.toContain('role="listitem"');
    expect(rendered.empty).not.toContain('Earlier today');
});

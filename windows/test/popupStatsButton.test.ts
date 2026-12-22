import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import nodePath from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, beforeAll, beforeEach, expect, it, vi } from 'vitest';

import { loadSettings, saveSettings } from '../src/main/store';
import { showInvitationCount } from '../src/shared/status';
import { type AppSettings } from '../src/shared/types';
import { sanitizeUpdate } from '../src/shared/validate';

const profile = vi.hoisted(() => ({ directory: '' }));

vi.mock('electron', () => ({
    app: { isPackaged: true, getPath: () => profile.directory },
    safeStorage: { isEncryptionAvailable: () => false },
}));
vi.mock('../src/main/log', () => ({ log: { warn: vi.fn() } }));

const renderer = `
import { createElement } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { Popup } from './src/renderer/Popup';
import { Settings } from './src/renderer/Settings';
import { Stats } from './src/renderer/Stats';
import { DailyBriefing } from './src/renderer/Productivity';

const now = new Date();
const event = {
    title: 'Review', start: new Date(now.getTime() - 60000).toISOString(),
    end: new Date(now.getTime() + 1800000).toISOString(),
    changeKey: 'key', isOrganizer: false, isAllDay: false, isCancelled: false,
    responseType: 'notResponded', categories: [], platform: 'generic', isRecurring: false,
};

const snap = {
    settings,
    events: [{...event, id: 'a'}, {...event, id: 'b'}],
    sync: { phase: 'ok', lastSuccess: now.toISOString() },
    demo: false,
    version: 'test',
    taskbarLight: false,
    logPath: '',
    noteIds: [],
    participantGroups: { account: 'calendar-owner', groups: [] },
};
console.log(JSON.stringify({
    popup: renderToStaticMarkup(createElement(Popup, { snap })),
    preferences: renderToStaticMarkup(createElement(Settings, { snap })),
    summary: renderToStaticMarkup(createElement(DailyBriefing, { snap, now })),
    inline: renderToStaticMarkup(createElement(Stats, { snap, onBack: () => {} })) ,
}));
`;

const root = fileURLToPath(new URL('..', import.meta.url));
let rendererBundle: string;

beforeAll(async () => {
    const bundled = await build({
        stdin: { contents: renderer, resolveDir: root, loader: 'ts' },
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
    rendererBundle = bundled.outputFiles[0].text;
});
beforeEach(() => {
    profile.directory = mkdtempSync(nodePath.join(tmpdir(), 'owa-stats-button-'));
});
afterEach(() => rmSync(profile.directory, { recursive: true, force: true }));

function renderWidget(settings: AppSettings): {
    popup: string;
    preferences: string;
    summary: string;
    inline: string;
} {
    const output = execFileSync(process.execPath, ['--input-type=module'], {
        cwd: root,
        input: `const settings = ${JSON.stringify(settings)};\n${rendererBundle}`,
        encoding: 'utf8',
    });
    return JSON.parse(output) as ReturnType<typeof renderWidget>;
}

function saveStatsButton(showStatsButton: boolean) {
    const current = loadSettings();
    saveSettings(sanitizeUpdate({ settings: { ...current, showStatsButton } }, current).settings);
}

it('shows statistics, focus and settings in the toolbar unless explicitly hidden', () => {
    const newProfile = loadSettings();
    expect(newProfile.showStatsButton).toBe(true);
    const toolbar = renderWidget({ ...newProfile, language: 'en' }).popup.split(
        'id="popup-actions"',
    )[0];
    for (const label of ['Meeting statistics', 'Focus Time', 'Settings'])
        expect(toolbar).toContain(`aria-label="${label}"`);

    const legacyFile = nodePath.join(profile.directory, 'settings.json');
    writeFileSync(legacyFile, JSON.stringify({ theme: 'dark', language: 'en' }));
    const legacy = loadSettings();
    expect(legacy.theme).toBe('dark');
    expect(legacy).toMatchObject({
        showSearchButton: true,
        showCreateMeetingButton: true,
        showFindTimeButton: true,
        showRefreshButton: true,
        showStatsButton: true,
    });
    expect(renderWidget(legacy).popup).toContain('aria-label="Meeting statistics"');
});

it('persists the enabled and disabled states and renders the corresponding toolbar', () => {
    saveStatsButton(true);
    const enabled = { ...loadSettings(), language: 'en' as const };
    const enabledView = renderWidget(enabled);
    expect(enabled.showStatsButton).toBe(true);
    expect(enabledView.popup).toContain('aria-label="Meeting statistics"');
    expect(enabledView.preferences).toContain(
        'role="switch" aria-checked="true" aria-label="Show the Meeting statistics button"',
    );
    expect(
        sanitizeUpdate({ settings: { showStatsButton: 'false' } }, enabled).settings
            .showStatsButton,
    ).toBe(true);

    saveStatsButton(false);
    const disabled = { ...loadSettings(), language: 'ru' as const };
    const disabledView = renderWidget(disabled);
    expect(disabled.showStatsButton).toBe(false);
    expect(disabledView.popup).not.toContain('aria-label="Статистика встреч"');
    expect(disabledView.preferences).toContain(
        'role="switch" aria-checked="false" aria-label="Показывать кнопку «Статистика встреч»"',
    );
});

const toolbarButtons = [
    ['showSearchButton', 'Search'],
    ['showCreateMeetingButton', 'Create meeting'],
    ['showFindTimeButton', 'Find free time'],
    ['showRefreshButton', 'Refresh'],
] as const;

it.each(toolbarButtons)('applies %s without hiding the other buttons', (key, label) => {
    const initial = { ...loadSettings(), language: 'en' as const };
    const initialView = renderWidget(initial);
    expect(initialView.popup).toContain(`aria-label="${label}"`);
    expect(initialView.preferences).toContain(
        `role="switch" aria-checked="true" aria-label="Show the ${label} button"`,
    );

    const disabled = sanitizeUpdate({ settings: { ...initial, [key]: false } }, initial).settings;
    saveSettings(disabled);
    const stored = loadSettings();
    expect(stored[key]).toBe(false);
    const view = renderWidget(stored);
    expect(view.popup).not.toContain(`aria-label="${label}"`);
    expect(view.preferences).toContain(
        `role="switch" aria-checked="false" aria-label="Show the ${label} button"`,
    );
    for (const [otherKey, otherLabel] of toolbarButtons) {
        if (otherKey !== key) expect(view.popup).toContain(`aria-label="${otherLabel}"`);
    }
    expect(view.popup).toContain('aria-label="Settings"');
    expect(view.popup).toContain('aria-label="Close"');

    saveSettings(sanitizeUpdate({ settings: { ...stored, [key]: true } }, stored).settings);
    expect(renderWidget(loadSettings()).popup).toContain(`aria-label="${label}"`);
});

it('hides both counters by default and lets users opt in independently', () => {
    const base = { ...loadSettings(), language: 'en' as const };
    const initial = renderWidget(base);
    expect(initial.summary).toContain('Daily briefing');
    expect(initial.popup).not.toContain('invites-head');
    expect(initial.summary).not.toContain('Unanswered invitations');
    expect(initial.summary).not.toContain('Overlaps');
    expect(initial.inline).toContain('Open in window');
    expect(initial.inline).toContain('Back');
    expect(initial.preferences).toContain('aria-checked="false" aria-label="Overlapping meetings"');
    saveSettings(sanitizeUpdate({ settings: { ...base, showUnanswered: true } }, base).settings);
    const enabled = loadSettings();
    const pending = renderWidget(enabled);
    expect(pending.popup).toContain('invites-head');
    expect(pending.summary).toContain('Unanswered invitations');
    expect(pending.summary).not.toContain('Overlaps');
    expect(showInvitationCount(enabled)).toBe(true);
    const other = renderWidget({ ...enabled, showUnanswered: false, showConflicts: true });
    expect(other.popup).not.toContain('invites-head');
    expect(other.summary).toContain('Overlaps');
    expect(other.summary).not.toContain('Unanswered invitations');
    const off = { ...enabled, showDaySummary: false, showConflicts: true };
    saveSettings(off);
    expect(renderWidget(loadSettings()).summary).toBe('');
    expect(showInvitationCount(loadSettings())).toBe(false);
    expect(
        sanitizeUpdate({ settings: { showUnanswered: 'true' } }, base).settings.showUnanswered,
    ).toBe(false);
});

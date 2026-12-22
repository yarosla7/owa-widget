import { useCallback, useEffect, useRef, useState } from 'react';

import { MCP_SETUP_DEFAULTS, type McpAccess, type McpUiState } from '../shared/mcp';
import { type Snapshot } from '../shared/types';

import { api } from './api';
import { useI18n } from './hooks';
import { McpAdapterSetup } from './McpAdapterSetup';

const TEXT = {
    ru: {
        enable: 'Разрешить доступ через Local MCP',
        titles: 'Показывать названия встреч',
        summary: 'Сводка по встречам для агента',
        scope: 'Чтение загруженных встреч с учётом разрешений ниже. Пустой список не гарантирует, что время свободно. Изменение календаря, участники, описания, ссылки и заметки недоступны.',
        consent:
            'Для нового аккаунта заранее выбраны Local MCP, сводка и названия встреч. Расширение доступа требует системного подтверждения. Выключение действует сразу.',
        privacy: 'Режим приватности скрывает названия, даже если доступ к ним разрешен.',
        provider:
            'AI-клиент может передать прочитанные данные своему провайдеру. Используйте подключение только в соответствии с политикой вашей компании.',
        prerequisite:
            'Для запуска локального MCP-помощника AI-клиенту нужен Node.js 26.14 или новее в ветке 26.x. Добавьте эту конфигурацию в клиент с поддержкой MCP; OWA Widget должен оставаться запущенным.',
        standalone:
            'Добавьте конфигурацию в MCP-клиент. OWA Widget должен оставаться запущенным. Node.js устанавливать отдельно не требуется.',
        adapterMissing: 'MCP-адаптер еще не установлен',
        adapterFolder: 'Папка MCP-адаптера',
        adapterInstall:
            'Адаптер входит в установщик. Проверьте установку виджета и нажмите «Обновить состояние».',
        loading: 'Проверяем состояние Local MCP…',
        applying: 'Применяем разрешения…',
        running: 'Local MCP работает',
        disabled: 'Доступ выключен',
        unavailable: 'Local MCP недоступен. Обновите состояние или выключите доступ.',
        demo: 'Демо: передаются только вымышленные данные.',
        browserDemo: 'Local MCP недоступен в браузерном демо.',
        refresh: 'Обновить состояние',
        configuration: 'Конфигурация подключения',
        copy: 'Скопировать конфигурацию',
        copied: 'Конфигурация скопирована',
        loadError: 'Не удалось проверить состояние Local MCP. Повторите попытку.',
        updateError:
            'Не удалось изменить разрешения Local MCP. Обновите состояние и повторите попытку.',
        copyError: 'Не удалось скопировать конфигурацию. Повторите попытку.',
    },
    en: {
        enable: 'Allow access through Local MCP',
        titles: 'Show meeting titles',
        summary: 'Meeting summary for the agent',
        scope: 'Read-only access to loaded meetings with the permissions below. An empty list does not guarantee availability. No calendar changes, attendees, descriptions, links or notes.',
        consent:
            'Local MCP, daily summaries and meeting titles are preselected for new accounts. Granting access requires native confirmation. Revocation is immediate.',
        privacy: 'Privacy mode hides titles even when access to them is allowed.',
        provider:
            'The AI client may send the data it reads to its provider. Use this connection only in accordance with your company policy.',
        prerequisite:
            'The AI client needs Node.js 26.14 or later within 26.x to start the local MCP helper. Add this configuration to an MCP-compatible client; OWA Widget must remain running.',
        standalone:
            'Add this configuration to your MCP client. OWA Widget must remain running. A separate Node.js installation is not required.',
        adapterMissing: 'The MCP adapter is not installed yet',
        adapterFolder: 'MCP adapter folder',
        adapterInstall:
            'The adapter is included in the installer. Check your installation and select Refresh status.',
        loading: 'Checking Local MCP…',
        applying: 'Applying access settings…',
        running: 'Local MCP is running',
        disabled: 'Access is off',
        unavailable: 'Local MCP is unavailable. Refresh its status or turn access off.',
        demo: 'Demo: only fictional data is shared.',
        browserDemo: 'Local MCP is unavailable in the browser demo.',
        refresh: 'Refresh status',
        configuration: 'Connection configuration',
        copy: 'Copy configuration',
        copied: 'Configuration copied',
        loadError: 'Could not check Local MCP status. Try again.',
        updateError: 'Could not change Local MCP access. Refresh its status and try again.',
        copyError: 'Could not copy the configuration. Try again.',
    },
} as const;

type PanelError = 'loadError' | 'updateError' | 'copyError';
type PanelText = (typeof TEXT)[keyof typeof TEXT];

function runtimeHint(state: McpUiState | null, text: PanelText) {
    return state?.runtime === 'standalone' ? text.standalone : text.prerequisite;
}

function panelStatus(state: McpUiState | null, loading: boolean, busy: boolean, text: PanelText) {
    if (loading) return text.loading;
    if (busy) return text.applying;
    if (browserDemo(state)) return text.browserDemo;
    if (!state || state.error === 'unavailable') return text.unavailable;
    if (state.adapter && !state.adapter.installed) return text.adapterMissing;
    if (state.demo) return `${state.running ? text.running : text.disabled}. ${text.demo}`;
    return state.running ? text.running : text.disabled;
}

function browserDemo(state: McpUiState | null) {
    return !!state?.demo && state.error === 'unavailable' && !state.running;
}

function controlsLocked(state: McpUiState | null, loading: boolean, busy: boolean) {
    return loading || busy || !state || browserDemo(state);
}

export function McpPanel({ snap, reveal = false }: { snap: Snapshot; reveal?: boolean }) {
    const section = useRef<HTMLElement>(null);
    useEffect(() => {
        if (reveal) section.current?.scrollIntoView({ block: 'start' });
    }, [reveal]);
    const { lang } = useI18n(snap);
    const text = TEXT[lang];
    const [state, setState] = useState<McpUiState | null>(null);
    const [loading, setLoading] = useState(true);
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState<PanelError | null>(null);
    const [copied, setCopied] = useState(false);
    const mounted = useRef(false);
    const changing = useRef(false);
    const revision = useRef(0);

    useEffect(() => {
        mounted.current = true;
        return () => {
            mounted.current = false;
            revision.current += 1;
        };
    }, []);

    const refresh = useCallback(() => {
        if (!mounted.current || changing.current) return Promise.resolve();
        revision.current += 1;
        const { current } = revision;
        return api
            .getMcpState()
            .then((next) => {
                if (!mounted.current || revision.current !== current) return;
                setState(next);
                setError(null);
                setCopied(false);
            })
            .catch(() => {
                if (!mounted.current || revision.current !== current) return;
                setState(null);
                setError('loadError');
            })
            .finally(() => {
                if (mounted.current && revision.current === current) setLoading(false);
            });
    }, []);

    useEffect(() => {
        void refresh();
    }, [refresh, snap.settings.privacyMode, snap.sync.phase, snap.sync.lastSuccess]);

    async function changeAccess(access: McpAccess) {
        if (!state || browserDemo(state) || changing.current) return;
        changing.current = true;
        revision.current += 1;
        const { current } = revision;
        setBusy(true);
        setError(null);
        setCopied(false);
        if (!access.enabled) setState({ ...state, access, running: false, configuration: '' });
        try {
            const next = await api.setMcpAccess(access);
            if (mounted.current && revision.current === current) setState(next);
        } catch {
            if (mounted.current && revision.current === current) {
                setState(null);
                setError('updateError');
            }
        } finally {
            changing.current = false;
            if (mounted.current && revision.current === current) setBusy(false);
        }
    }

    async function copyConfiguration() {
        if (!state?.running || !state.configuration || busy) return;
        const { current } = revision;
        setError(null);
        setCopied(false);
        try {
            await api.copyText(state.configuration);
            if (mounted.current && revision.current === current) setCopied(true);
        } catch {
            if (mounted.current && revision.current === current) setError('copyError');
        }
    }

    const enabled = state?.access.enabled ?? false;
    const unavailable = !state || state.error === 'unavailable';
    const status = panelStatus(state, loading, busy, text);
    const controlsDisabled = controlsLocked(state, loading, busy);
    const configuration = state?.running ? state.configuration : '';

    return (
        <section aria-label='Local MCP' ref={section}>
            <h2>Local MCP</h2>
            <div className='card' aria-busy={loading || busy}>
                <div className='setting-row'>
                    <div className='label'>
                        <div>{text.enable}</div>
                        <div className='hint'>{text.scope}</div>
                    </div>
                    <button
                        type='button'
                        role='switch'
                        aria-checked={enabled}
                        aria-label={text.enable}
                        className='switch'
                        disabled={controlsDisabled}
                        onClick={() => {
                            void changeAccess(
                                enabled
                                    ? { enabled: false, allowTitles: false }
                                    : MCP_SETUP_DEFAULTS,
                            );
                        }}
                    />
                </div>
                {(['allowSummary', 'allowTitles'] as const).map((key) => (
                    <div className='setting-row' key={key}>
                        <label>
                            <input
                                type='checkbox'
                                checked={state?.access[key] ?? false}
                                disabled={controlsDisabled || !enabled}
                                onChange={(event) => {
                                    if (state)
                                        void changeAccess({
                                            ...state.access,
                                            [key]: event.target.checked,
                                        });
                                }}
                            />{' '}
                            {key === 'allowSummary' ? text.summary : text.titles}
                        </label>
                    </div>
                ))}
                <div className='setting-row'>
                    <div className='hint'>{text.privacy}</div>
                </div>
                <div className='setting-row'>
                    <div className='hint'>{text.consent}</div>
                </div>
                <div className='setting-row'>
                    <div className='hint'>{text.provider}</div>
                </div>
                <div className='setting-row'>
                    <div
                        className={`msg ${unavailable && !loading && !state?.demo ? 'bad' : ''}`}
                        role='status'
                    >
                        {status}
                    </div>
                    <button
                        type='button'
                        className='btn compact'
                        disabled={loading || busy}
                        onClick={() => {
                            setLoading(true);
                            void refresh();
                        }}
                    >
                        {text.refresh}
                    </button>
                </div>
                <McpAdapterSetup
                    state={state}
                    label={text.adapterFolder}
                    hint={text.adapterInstall}
                />
                {error && (
                    <div className='setting-row msg bad' role='alert'>
                        {text[error]}
                    </div>
                )}
                {configuration && (
                    <div className='support-preview'>
                        <div className='hint'>{runtimeHint(state, text)}</div>
                        <h3>{text.configuration}</h3>
                        <pre style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
                            {configuration}
                        </pre>
                        <button
                            type='button'
                            className='btn compact'
                            disabled={busy}
                            onClick={() => {
                                void copyConfiguration();
                            }}
                        >
                            {text.copy}
                        </button>
                        {copied && (
                            <div className='hint' role='status'>
                                {text.copied}
                            </div>
                        )}
                    </div>
                )}
            </div>
        </section>
    );
}

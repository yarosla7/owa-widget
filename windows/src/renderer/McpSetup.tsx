import { useEffect, useRef, useState } from 'react';

import { MCP_SETUP_DEFAULTS } from '../shared/mcp';
import { type Snapshot } from '../shared/types';

import { api } from './api';
import { useI18n } from './hooks';

export function McpSetup({ snap, onDone }: { snap: Snapshot; onDone: (enabled: boolean) => void }) {
    const { lang } = useI18n(snap);
    const en = lang === 'en';
    const ref = useRef<HTMLDialogElement>(null);
    const [choice, setChoice] = useState(MCP_SETUP_DEFAULTS);
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState('');
    useEffect(() => {
        const dialog = ref.current!;
        dialog.showModal();
        return () => dialog.close();
    }, []);
    async function apply() {
        if (!choice.enabled) {
            onDone(false);
            return;
        }
        setBusy(true);
        setError('');
        try {
            const state = await api.setMcpAccess(choice);
            if (state.access.enabled) onDone(true);
            else
                setError(
                    en
                        ? 'Reading was not allowed. You can skip this step.'
                        : 'Чтение не разрешено. Можно пропустить этот шаг.',
                );
        } catch {
            setError(
                en
                    ? 'Could not save access. Check Local MCP in Settings.'
                    : 'Не удалось сохранить доступ. Проверьте Local MCP в настройках.',
            );
        } finally {
            setBusy(false);
        }
    }
    const rows = [
        [
            'enabled',
            'Local MCP',
            en
                ? 'Read only meetings already loaded for this account.'
                : 'Только чтение загруженного расписания этого аккаунта.',
        ],
        [
            'allowSummary',
            en ? 'Meeting summary for the agent' : 'Сводка по встречам для агента',
            en
                ? 'Daily count, times, status and last sync.'
                : 'Количество встреч за день, время, статусы и последнее обновление.',
        ],
        [
            'allowTitles',
            en ? 'Show meeting titles' : 'Показывать названия встреч',
            en ? 'Privacy mode always hides titles.' : 'В режиме приватности названия скрыты.',
        ],
    ] as const;
    return (
        <dialog
            className='mcp-setup'
            ref={ref}
            aria-labelledby='mcp-start'
            onCancel={(e) => {
                e.preventDefault();
                if (!busy) onDone(false);
            }}
        >
            <div className='row'>
                <strong className='grow'>OWA Widget</strong>
                <span className='sec'>{en ? 'Account setup' : 'Подключение аккаунта'}</span>
            </div>
            <h2 id='mcp-start'>{en ? 'Agent access to meetings' : 'Доступ агента к встречам'}</h2>
            <p>
                {en
                    ? 'Select what local MCP clients can read from this calendar.'
                    : 'Выберите, что локальные MCP-клиенты смогут читать из этого календаря.'}
            </p>
            {rows.map(([key, label, description]) => (
                <label key={key}>
                    <input
                        type='checkbox'
                        checked={!!choice[key] && choice.enabled}
                        disabled={busy || (key !== 'enabled' && !choice.enabled)}
                        onChange={(e) => setChoice({ ...choice, [key]: e.target.checked })}
                    />
                    <span>
                        <strong>{label}</strong>
                        <span className='hint'>{description}</span>
                    </span>
                </label>
            ))}
            <p className='mcp-scope'>
                {choice.enabled
                    ? en
                        ? 'Confirm access in the system dialog. The client may send data to its AI provider.'
                        : 'Подтвердите доступ в системном окне. Клиент может передавать данные своему поставщику ИИ.'
                    : en
                      ? 'Agent access is off.'
                      : 'Доступ агента выключен.'}
            </p>
            {error && (
                <p role='alert' className='msg bad'>
                    {error}
                </p>
            )}
            <div className='row'>
                <button type='button' className='btn' disabled={busy} onClick={() => onDone(false)}>
                    {en ? 'Skip' : 'Пропустить'}
                </button>
                <button
                    type='button'
                    className='btn primary'
                    disabled={busy}
                    onClick={() => {
                        void apply();
                    }}
                >
                    {en ? 'Continue' : 'Продолжить'}
                </button>
            </div>
        </dialog>
    );
}

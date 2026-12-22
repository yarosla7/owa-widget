import { useMemo } from 'react';

import { conflictsOf } from '../shared/conflicts';
import { displayTitle, isEffectivelyCancelled, joinUrlForActions, sameDay } from '../shared/events';
import { duration, hm, range } from '../shared/format';
import { type Span, spanMinutes } from '../shared/freeTime';
import { type Dict, type Lang } from '../shared/i18n';
import { layoutDay, type TimelineBlock } from '../shared/timeline';
import { type CalendarEvent } from '../shared/types';

import { eventColor, joinHost } from './hooks';
import { Icon } from './icons';
import { meetingMenuProps } from './meetingMenu';
import { MeetingPager, useMeetingPage } from './MeetingPager';

interface Props {
    events: CalendarEvent[];
    currentId?: string;
    gaps?: Span[];
    day: Date;
    now: Date;
    t: Dict;
    lang: Lang;
    noteIds: string[];
    onOpen: (event: CalendarEvent) => void;
    onJoin: (event: CalendarEvent) => void;
    onExpand: () => void;
}

export function PopupAgenda({
    events,
    currentId,
    gaps = [],
    day,
    now,
    t,
    lang,
    noteIds,
    onOpen,
    onJoin,
    onExpand,
}: Props) {
    const blocks = useMemo(() => layoutDay(events, day), [events, day]);
    const ordered = useMemo(() => blocks.map((block) => block.event), [blocks]);
    const today = sameDay(day, now);
    const nowMin = now.getHours() * 60 + now.getMinutes();
    const next = today ? blocks.find((block) => block.endMin > nowMin) : undefined;
    const page = useMeetingPage(ordered, next?.event.id);
    const visible = blocks.slice(page.start - 1, page.end);
    const past = today ? visible.filter((block) => block.endMin <= nowMin) : [];
    const upcoming = today
        ? visible.filter((block) => block.endMin > nowMin && block.event.id !== currentId)
        : visible;
    const noted = useMemo(() => new Set(noteIds), [noteIds]);

    const row = (block: TimelineBlock, index: number) => {
        const event = block.event;
        const gap =
            index > 0 && upcoming[index] === block
                ? gaps.find((w) => w.end === Date.parse(event.start))
                : undefined;
        const link = joinUrlForActions(event);
        const host = joinHost(event.platform, link);
        const cancelled = isEffectivelyCancelled(event);
        return (
            <div key={event.id} role='listitem'>
                {gap && (
                    <button
                        type='button'
                        className='agenda-gap'
                        popoverTarget='popup-focus'
                        title='Focus Time'
                    >
                        <Icon name='clock' size={14} />
                        {t.freeBlock} {duration(spanMinutes(gap), t)}
                    </button>
                )}
                <div
                    className={`agenda-meeting${cancelled ? ' cancelled' : ''}${event.responseType === 'declined' ? ' declined' : ''}`}
                    style={{ ['--c' as string]: eventColor(event) }}
                    {...meetingMenuProps(event.id)}
                >
                    <button
                        type='button'
                        className='agenda-meeting-main'
                        aria-label={[
                            displayTitle(event),
                            range(event.start, event.end, lang),
                            event.accountLabel,
                        ]
                            .filter(Boolean)
                            .join(', ')}
                        title={displayTitle(event)}
                        onClick={() => onOpen(event)}
                    >
                        <span className='agenda-time tnum'>
                            <time dateTime={event.start}>{hm(event.start, lang)}</time>
                            <time dateTime={event.end}>{hm(event.end, lang)}</time>
                        </span>
                        <span className='agenda-info'>
                            <span className='agenda-title'>
                                {displayTitle(event)}
                                {noted.has(event.id) && (
                                    <span
                                        className='note-mark'
                                        title={t.noteMarker}
                                        aria-label={t.noteMarker}
                                    >
                                        <Icon name='pencil' size={12} />
                                    </span>
                                )}
                            </span>
                            <span className='agenda-meta'>
                                {[host, event.organizer, event.accountLabel]
                                    .filter(Boolean)
                                    .join(' · ')}
                            </span>
                            {cancelled ? (
                                <span className='agenda-status'>
                                    {lang === 'ru' ? 'Отменена' : 'Cancelled'}
                                </span>
                            ) : event.responseType === 'declined' ? (
                                <span className='agenda-status'>
                                    {lang === 'ru' ? 'Отклонена' : 'Declined'}
                                </span>
                            ) : event.responseType === 'tentative' ? (
                                <span className='agenda-status'>
                                    {lang === 'ru' ? 'Под вопросом' : 'Tentative'}
                                </span>
                            ) : null}
                            {!cancelled &&
                                event.responseType !== 'declined' &&
                                conflictsOf(event, events).length > 0 && (
                                    <span className='agenda-conflict'>{t.conflictTag}</span>
                                )}
                        </span>
                    </button>
                    {link && (
                        <button
                            type='button'
                            className='agenda-join'
                            aria-label={`${t.join}${host ? ` · ${host}` : ''}: ${displayTitle(event)}`}
                            title={host ? `${t.join} · ${host}` : t.join}
                            onClick={() => onJoin(event)}
                        >
                            <Icon name='video' size={16} />
                        </button>
                    )}
                </div>
            </div>
        );
    };

    return (
        <section className='popup-agenda' aria-label={t.meetingList}>
            <div className='agenda-heading'>
                <h2>{lang === 'ru' ? 'Расписание' : 'Schedule'}</h2>
                <span className='sec tnum'>{ordered.length}</span>
                <button type='button' className='agenda-calendar' onClick={onExpand}>
                    {lang === 'ru' ? 'Календарь' : 'Calendar'}
                    <Icon name='expand' size={13} />
                </button>
            </div>
            {page.pages > 1 && <MeetingPager {...page} t={t} />}
            <div className='agenda-rows scroll'>
                {past.length > 0 && (
                    <details className='agenda-past'>
                        <summary>
                            {lang === 'ru' ? 'Ранее сегодня' : 'Earlier today'} · {past.length}
                        </summary>
                        <div
                            role='list'
                            aria-label={lang === 'ru' ? 'Прошедшие встречи' : 'Past meetings'}
                        >
                            {past.map(row)}
                        </div>
                    </details>
                )}
                <div role='list' aria-label={t.meetingList}>
                    {upcoming.map(row)}
                </div>
                {!ordered.length && <div className='agenda-empty'>{t.noMeetings}</div>}
                {ordered.length > 0 &&
                    !upcoming.length &&
                    today &&
                    !visible.some((b) => b.event.id === currentId) && (
                        <div className='agenda-empty'>
                            {next
                                ? lang === 'ru'
                                    ? 'Следующие встречи — на другой странице'
                                    : 'More meetings on another page'
                                : lang === 'ru'
                                  ? 'На сегодня встреч больше нет'
                                  : 'No more meetings today'}
                        </div>
                    )}
            </div>
        </section>
    );
}

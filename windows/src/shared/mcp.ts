export interface McpAccess {
    enabled: boolean;
    allowTitles: boolean;
    /** Missing on legacy grants. Never infer permission on upgrade. */
    allowSummary?: boolean;
}
export const MCP_SETUP_DEFAULTS: Readonly<McpAccess> = {
    enabled: true,
    allowTitles: true,
    allowSummary: true,
};

export function widensAccess(previous: McpAccess, next: McpAccess): boolean {
    return (
        next.enabled &&
        (!previous.enabled ||
            (next.allowTitles && !previous.allowTitles) ||
            (next.allowSummary === true && !previous.allowSummary))
    );
}
export interface McpUiState {
    access: McpAccess;
    running: boolean;
    configuration: string;
    runtime?: 'standalone' | 'node';
    adapter?: { directory: string; installed: boolean };
    error?: 'unavailable';
    demo?: boolean;
}
export interface McpApi {
    getMcpState(): Promise<McpUiState>;
    /** Widening access requires native consent; reductions apply immediately. */
    setMcpAccess(access: McpAccess): Promise<McpUiState>;
}

export const MCP_TOOL_NAMES = [
    'get_status',
    'list_meetings',
    'get_meeting',
    'search_meetings',
    'get_meeting_summary',
] as const;
export type McpToolName = (typeof MCP_TOOL_NAMES)[number];

export function parseMcpAccess(raw: unknown): McpAccess {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw))
        throw new Error('Недопустимые разрешения MCP');
    const r = raw as Record<string, unknown>;
    if (
        typeof r.enabled !== 'boolean' ||
        typeof r.allowTitles !== 'boolean' ||
        (Object.hasOwn(r, 'allowSummary') && typeof r.allowSummary !== 'boolean') ||
        Object.keys(r).some((k) => k !== 'enabled' && k !== 'allowTitles' && k !== 'allowSummary')
    )
        throw new Error('Недопустимые разрешения MCP');
    return {
        enabled: r.enabled,
        allowTitles: r.allowTitles,
        ...(Object.hasOwn(r, 'allowSummary') && r.allowSummary === true
            ? { allowSummary: true }
            : {}),
    };
}

import AppKit
import KeelUI

/// The prototype's own icons as the browser gets them: the lines of its icon sheet for every icon that Keel uses (`k-card` has no
/// line there; it is written out at `account.html` line 3, `k-lock-pick` in `lock.html`; the signs with `i-` stand in
/// `keel-glass.css`). macOS draws them here by itself, so that Keel's drawing is measured
/// against the source and never against itself.
@MainActor
enum IconSourceSheet {
    static let symbols = #"""
<symbol id="k-sidebar" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.75 4.5h8.5a2.5 2.5 0 012.5 2.5v6a2.5 2.5 0 01-2.5 2.5h-8.5a2.5 2.5 0 01-2.5-2.5v-6a2.5 2.5 0 012.5-2.5zM8.25 4.5v11"/></g></symbol>
<symbol id="k-bell" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 14.25c1.25-.9 2-1.75 2-3.25V7.75a4.5 4.5 0 019 0V11c0 1.5.75 2.35 2 3.25zM8.25 16.25a2.25 2.25 0 003.5 0"/></g></symbol>
<symbol id="k-bell-slash" viewBox="0 0 20 20"><clipPath id="k-cut"><path d="M2.5 0H20V17.5zM0 2.5V20H17.5z"/></clipPath><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path clip-path="url(#k-cut)" d="M3.5 14.25c1.25-.9 2-1.75 2-3.25V7.75a4.5 4.5 0 019 0V11c0 1.5.75 2.35 2 3.25zM8.25 16.25a2.25 2.25 0 003.5 0"/><path d="M3.25 3.25l13.5 13.5"/></g></symbol>
<symbol id="k-lock-open" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.25 9.25h7a2 2 0 012 2v3.5a2 2 0 01-2 2h-7a2 2 0 01-2-2v-3.5a2 2 0 012-2zM10.5 9.25V6.38a3.13 3.13 0 016.25 0V8"/></g></symbol>
<symbol id="k-grid" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.75 3.25h2a1.5 1.5 0 011.5 1.5v2a1.5 1.5 0 01-1.5 1.5h-2a1.5 1.5 0 01-1.5-1.5v-2a1.5 1.5 0 011.5-1.5zM13.25 3.25h2a1.5 1.5 0 011.5 1.5v2a1.5 1.5 0 01-1.5 1.5h-2a1.5 1.5 0 01-1.5-1.5v-2a1.5 1.5 0 011.5-1.5zM4.75 11.75h2a1.5 1.5 0 011.5 1.5v2a1.5 1.5 0 01-1.5 1.5h-2a1.5 1.5 0 01-1.5-1.5v-2a1.5 1.5 0 011.5-1.5zM13.25 11.75h2a1.5 1.5 0 011.5 1.5v2a1.5 1.5 0 01-1.5 1.5h-2a1.5 1.5 0 01-1.5-1.5v-2a1.5 1.5 0 011.5-1.5z"/></g></symbol>
<symbol id="k-list" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M7.75 5h9M7.75 10h9M7.75 15h9"/></g><path d="M2.5 5a1 1 0 102 0a1 1 0 10-2 0zM2.5 10a1 1 0 102 0a1 1 0 10-2 0zM2.5 15a1 1 0 102 0a1 1 0 10-2 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-eye" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3 10c1.65-3.35 4.1-5 7-5s5.35 1.65 7 5c-1.65 3.35-4.1 5-7 5s-5.35-1.65-7-5zM7.6 10a2.4 2.4 0 104.8 0a2.4 2.4 0 10-4.8 0z"/></g></symbol>
<symbol id="k-plus" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10 4.25v11.5M4.25 10h11.5"/></g></symbol>
<symbol id="k-minus" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.25 10h11.5"/></g></symbol>
<symbol id="k-pencil" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M13.75 3.5a1.95 1.95 0 012.75 2.75L6.9 15.85l-3.65.9.9-3.65zM12 5.25L14.75 8"/></g></symbol>
<symbol id="k-trash" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.75 5.5h12.5M8.25 5.5V4.25a1 1 0 011-1h1.5a1 1 0 011 1V5.5M5.5 5.5l.5 9.9a1.5 1.5 0 001.5 1.35h5a1.5 1.5 0 001.5-1.35l.5-9.9M8.25 8.75v4.75M11.75 8.75v4.75"/></g></symbol>
<symbol id="k-card" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="4.25" y="2.75" width="11.5" height="14.5" rx="2.25"/><path d="M6.75 10.500L9 8.250L10.750 9.750L13.250 6.750M7 13.750H13"/></g></symbol>
<symbol id="k-chart-line" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 3.25v12a1.5 1.5 0 001.5 1.5h12M6.5 12.75l3-3.5 2.5 2.25 4.5-5.75"/></g></symbol>
<symbol id="k-pop-out" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M9 3.25h5.75a2 2 0 012 2v4.5a2 2 0 01-2 2H9a2 2 0 01-2-2v-4.5a2 2 0 012-2zM7 5.75h9.75M4.5 8.4a2 2 0 00-1.25 1.85v4.5a2 2 0 002 2H11a2 2 0 002-2v-.5"/></g></symbol>
<symbol id="k-arrow-up-right" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.5 14.5l9-9M7.75 5.5h6.75v6.75"/></g></symbol>
<symbol id="k-xmark" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.25 5.25l9.5 9.5M14.75 5.25l-9.5 9.5"/></g></symbol>
<symbol id="k-close" viewBox="0 0 14 14"><path fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" d="M4.2 4.2l5.6 5.6M9.8 4.2l-5.6 5.6"/></symbol>
<symbol id="k-clear" viewBox="-9 -9 18 18"><circle r="7" fill="var(--ctl-f)"/><path d="M-2.8-2.8l5.6 5.6M2.8-2.8l-5.6 5.6" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></symbol>
<symbol id="k-star" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10 3.35L11.94 7.93L16.9 8.36L13.14 11.62L14.26 16.47L10 13.9L5.74 16.47L6.86 11.62L3.1 8.36L8.06 7.93z"/></g></symbol>
<symbol id="k-star-fill" viewBox="0 0 20 20"><path d="M9.31 3.06A.75.75 0 0110.69 3.06L12.45 7.22L16.96 7.61A.75.75 0 0117.39 8.93L13.97 11.89L14.99 16.3A.75.75 0 0113.87 17.11L10 14.78L6.13 17.11A.75.75 0 015.01 16.3L6.03 11.89L2.61 8.93A.75.75 0 013.04 7.61L7.55 7.22z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-chevron-up" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.75 12.5L10 7.25l5.25 5.25"/></g></symbol>
<symbol id="k-chevron-down" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.75 7.5L10 12.75l5.25-5.25"/></g></symbol>
<symbol id="k-chevron-left" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M12.5 4.75L7.25 10l5.25 5.25"/></g></symbol>
<symbol id="k-chevron-right" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M7.5 4.75L12.75 10 7.5 15.25"/></g></symbol>
<symbol id="k-play" viewBox="0 0 20 20"><path d="M5.75 5.53A1.75 1.75 0 018.37 4.01L16.12 8.48A1.75 1.75 0 0116.12 11.52L8.37 15.99A1.75 1.75 0 015.75 14.47z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-pause" viewBox="0 0 20 20"><path d="M6.25 3.75h1.25a1.25 1.25 0 011.25 1.25v10a1.25 1.25 0 01-1.25 1.25h-1.25a1.25 1.25 0 01-1.25-1.25v-10a1.25 1.25 0 011.25-1.25zM12.5 3.75h1.25a1.25 1.25 0 011.25 1.25v10a1.25 1.25 0 01-1.25 1.25h-1.25a1.25 1.25 0 01-1.25-1.25v-10a1.25 1.25 0 011.25-1.25z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-ellipsis" viewBox="0 0 20 20"><path d="M3.5 10a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM8.5 10a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM13.5 10a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-gear" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8.12 5.1L8.48 3.17A7 7 0 0111.52 3.17L11.88 5.1A5.25 5.25 0 0113.3 5.92L15.16 5.27A7 7 0 0116.68 7.9L15.19 9.18A5.25 5.25 0 0115.19 10.82L16.68 12.1A7 7 0 0115.16 14.73L13.3 14.08A5.25 5.25 0 0111.88 14.9L11.52 16.83A7 7 0 018.48 16.83L8.12 14.9A5.25 5.25 0 016.7 14.08L4.84 14.73A7 7 0 013.32 12.1L4.81 10.82A5.25 5.25 0 014.81 9.18L3.32 7.9A7 7 0 014.84 5.27L6.7 5.92A5.25 5.25 0 018.12 5.1zM7.75 10a2.25 2.25 0 104.5 0a2.25 2.25 0 10-4.5 0z"/></g></symbol>
<symbol id="k-envelope-open" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 8.25L10 3.5l6.75 4.75v6.5a1.75 1.75 0 01-1.75 1.75H5a1.75 1.75 0 01-1.75-1.75zM3.5 8.5L10 12.5l6.5-4"/></g></symbol>
<symbol id="k-lock" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6.5 9.25h7a2 2 0 012 2v3.5a2 2 0 01-2 2h-7a2 2 0 01-2-2v-3.5a2 2 0 012-2zM6.75 9.25V6.5a3.25 3.25 0 016.5 0v2.75"/></g></symbol>
<symbol id="k-clock" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 10a6.75 6.75 0 1013.5 0a6.75 6.75 0 10-13.5 0zM10 6v4l2.75 1.75"/></g></symbol>
<symbol id="k-calendar" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.75 4.25h8.5a2.5 2.5 0 012.5 2.5v7.5a2.5 2.5 0 01-2.5 2.5h-8.5a2.5 2.5 0 01-2.5-2.5v-7.5a2.5 2.5 0 012.5-2.5zM3.25 8.25h13.5M6.75 2.75v2.5M13.25 2.75v2.5"/></g></symbol>
<symbol id="k-search" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 8.75a5.5 5.5 0 1011 0a5.5 5.5 0 10-11 0zM12.75 12.75l4 4"/></g></symbol>
<symbol id="k-check" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.5 10.5l3.5 3.75 7.5-8.5"/></g></symbol>
<symbol id="k-info" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 10a6.75 6.75 0 1013.5 0a6.75 6.75 0 10-13.5 0z"/><path stroke-width="2" d="M10 9.75v4.25"/></g><path d="M8.6 6.25a1.4 1.4 0 102.8 0a1.4 1.4 0 10-2.8 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-warning" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8.48 4.12A1.75 1.75 0 0111.52 4.12L17.29 14.12A1.75 1.75 0 0115.77 16.75H4.23A1.75 1.75 0 012.71 14.12z"/><path stroke-width="2" d="M10 6.75v3.5"/></g><path d="M8.75 13.75a1.25 1.25 0 102.5 0a1.25 1.25 0 10-2.5 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-error" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M7.2 3.25h5.6l3.95 3.95v5.6l-3.95 3.95H7.2L3.25 12.8V7.2z"/><path stroke-width="2" d="M7.5 7.5l5 5M12.5 7.5l-5 5"/></g></symbol>
<symbol id="k-wifi-off" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.12 11.25A8.5 8.5 0 015.77 8.88M7.99 7.99A8.5 8.5 0 0116.88 11.25M6.16 13.46A4.75 4.75 0 018.6 11.71M11.89 11.89A4.75 4.75 0 0113.84 13.46M3.25 3.25L16.75 16.75"/></g><path d="M8.75 16.25a1.25 1.25 0 102.5 0a1.25 1.25 0 10-2.5 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-refresh" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10.75 5H10a6 6 0 105.2 3M8.5 2.75L10.75 5 8.5 7.25"/></g></symbol>
<symbol id="k-briefcase" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.25 6.75h9.5a2 2 0 012 2v6a2 2 0 01-2 2h-9.5a2 2 0 01-2-2v-6a2 2 0 012-2zM7.25 6.75V4.75a1.5 1.5 0 011.5-1.5h2.5a1.5 1.5 0 011.5 1.5v2M3.25 10.75h13.5"/></g></symbol>
<symbol id="k-candles" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5 7v9.75M10 3.25V13M15 5.5V15"/><path fill="currentColor" stroke-width="1" d="M4 9.25h2v5.25H4zM9 5.5h2v5.25H9zM14 8h2v4h-2z"/></g></symbol>
<symbol id="k-layers" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10 2.9l7 3.6-7 3.6-7-3.6zM3 10l7 3.6 7-3.6M3 13.5l7 3.6 7-3.6"/></g></symbol>
<symbol id="k-options" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path stroke-opacity=".4" d="M3.25 10.5h13.5"/><path d="M3.25 14.25H9.5l7.25-8.5"/></g></symbol>
<symbol id="k-dollar" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M13 7.4C12.75 5.95 11.6 5 10 5 8.2 5 6.75 6 6.75 7.5s1.2 2.1 3.25 2.5 3.25 1 3.25 2.5S11.8 15 10 15c-1.6 0-2.75-.95-3-2.4M10 3.25V5M10 15v1.75"/></g></symbol>
<symbol id="k-link" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8.78 10.57A3.3 3.3 0 0013.75 10.92L15.8 8.87A3.3 3.3 0 0011.13 4.2L9.93 5.4M11.22 9.43A3.3 3.3 0 006.25 9.08L4.2 11.13A3.3 3.3 0 008.87 15.8L10.07 14.6"/></g></symbol>
<symbol id="k-sliders" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 5H5.25M8.75 5H16.75M5.25 5a1.75 1.75 0 103.5 0a1.75 1.75 0 10-3.5 0zM3.25 10H11.25M14.75 10H16.75M11.25 10a1.75 1.75 0 103.5 0a1.75 1.75 0 10-3.5 0zM3.25 15H7M10.5 15H16.75M7 15a1.75 1.75 0 103.5 0a1.75 1.75 0 10-3.5 0z"/></g></symbol>
<symbol id="k-grip" viewBox="0 0 20 20"><path d="M6 5a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM6 10a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM6 15a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM11 5a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM11 10a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0zM11 15a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-keyboard" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.5 5.5h9a2.25 2.25 0 012.25 2.25v4.5a2.25 2.25 0 01-2.25 2.25h-9a2.25 2.25 0 01-2.25-2.25v-4.5a2.25 2.25 0 012.25-2.25zM9 11.75h2"/></g><path d="M5.25 8.5a1 1 0 102 0a1 1 0 10-2 0zM9 8.5a1 1 0 102 0a1 1 0 10-2 0zM12.75 8.5a1 1 0 102 0a1 1 0 10-2 0zM5.25 11.75a1 1 0 102 0a1 1 0 10-2 0zM12.75 11.75a1 1 0 102 0a1 1 0 10-2 0z" fill="currentColor" stroke="none"/></symbol>
<symbol id="k-sort" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6.75 15.75V4.25M3.75 7.25l3-3 3 3M13.25 4.25v11.5M10.25 12.75l3 3 3-3"/></g></symbol>
<symbol id="k-arrow-down" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M10 3.75v12.5M4.75 11L10 16.25 15.25 11"/></g></symbol>
<symbol id="k-arrow-down-right" viewBox="0 0 20 20"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5.5 5.5l9 9M14.5 7.75v6.75H7.75"/></g></symbol>
<symbol id="k-lock-pick" viewBox="-2 0 12 12"><g fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M1.2 4.4 4 1.6l2.8 2.8M1.2 7.6 4 10.4l2.8-2.8"/></g></symbol>
<symbol id="i-ud" viewBox="0 0 16 16"><g fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 6.5l3-3 3 3M5 9.5l3 3 3-3"/></g></symbol>
<symbol id="i-dn" viewBox="0 0 16 16"><g fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M4 6l4 4 4-4"/></g></symbol>
<symbol id="i-rt" viewBox="0 0 16 16"><g fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M5.5 2.5L11 8l-5.5 5.5"/></g></symbol>
<symbol id="i-ck" viewBox="0 0 16 16"><g fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8.6l3.4 3.6L13 4"/></g></symbol>
"""#

    /// The names of the icons in the sheet, without `k-`; the four signs of the style sheet keep their `i-`.
    static var names: [String] {
        symbols.split(separator: "\n").compactMap { $0.split(separator: "\"").dropFirst().first.map { String($0.hasPrefix("k-") ? $0.dropFirst(2) : $0) } }
    }

    /// The picture that macOS makes of the source, `side` points wide, all in `ink` (and the circle of `k-clear` in `well`).
    static func picture(of icon: KeelIcon, side: CGFloat, ink: NSColor, well: NSColor = .clear) -> NSImage? {
        guard let line = symbols.split(separator: "\n").first(where: { $0.contains("id=\"k-\(icon.rawValue)\"") || $0.contains("id=\"\(icon.rawValue)\"") }) else { return nil }
        var svg = line.replacingOccurrences(of: "<symbol ", with: "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(side)\" height=\"\(side)\" ")
        svg = svg.replacingOccurrences(of: "</symbol>", with: "</svg>")
        // For a single line the two mean the same; macOS reads `stroke-opacity` beside a color with an alpha wrongly.
        svg = svg.replacingOccurrences(of: "stroke-opacity", with: "opacity")
        svg = svg.replacingOccurrences(of: "currentColor", with: web(ink))
        svg = svg.replacingOccurrences(of: "var(--ctl-f)", with: web(well))
        return NSImage(data: Data(svg.utf8))
    }

    private static func web(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB), c.alphaComponent > 0 else { return "none" }
        return "rgba(\(Int((c.redComponent * 255).rounded())),\(Int((c.greenComponent * 255).rounded())),\(Int((c.blueComponent * 255).rounded())),\(c.alphaComponent))"
    }
}

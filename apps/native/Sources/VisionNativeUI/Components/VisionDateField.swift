import SwiftUI
import VisionNativeCore

/// `DatePicker` (apps/frontend/src/components/shared/DatePicker.tsx): a button showing the
/// day in the app date format (or the placeholder) that opens a popover with a typed-date
/// field (`datePicker.inputLabel`), a calendar and, when allowed and set, Clear.
struct VisionDateField: View {
    let day: PlannedDay?
    let placeholder: String
    var allowClear = false
    var clearLabel: String?
    var invalid = false
    var disabled = false
    /// The field's own name (Start date, Due date). Without it two empty date fields on one form
    /// both read the placeholder, and a filled one only its day.
    var accessibilityName: String? = nil
    let settings: NativeAppSettings
    let strings: any Localizing
    let calendar: Calendar
    let onChange: (PlannedDay?) -> Void
    @State var isOpen = false
    @FocusState private var triggerFocused: Bool
    /// The last typed draft could not be read and was dropped when the popover closed; the
    /// field keeps its previous day and says so until the next change.
    @State var rejectedDraft = false
    @Environment(\.visionTheme) var theme

    /// The spoken value: the day (or the placeholder), then the invalid-format message when the
    /// last typed draft was dropped.
    static func spokenValue(day: String?, placeholder: String, rejection: String?) -> String {
        [day ?? placeholder, rejection].compactMap { $0 }.joined(separator: ". ")
    }

    private var rejection: String? {
        rejectedDraft ? strings.t(.datePickerInvalidFormat, ["format": settings.dateFormat.rawValue]) : nil
    }

    var body: some View {
        let shown = day.map { $0.text(format: settings.dateFormat) }
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
                (shown.map { Text(verbatim: $0).foregroundStyle(theme.foreground) }
                    ?? Text(verbatim: placeholder).visionPlaceholder(theme: theme))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.visionOutline)
        .disabled(disabled)
        // Only the wrapper below is a Tab stop; the button was a second one (UI audit #61).
        .focusable(false)
        // A tab stop like `PickerButton`, so a form's validation can move focus here; Space,
        // Return or Down opens the calendar.
        .focusable(!disabled)
        .focused($triggerFocused)
        .onChange(of: isOpen) { _, open in
            if !open && !disabled { triggerFocused = true }
        }
        .onKeyPress(keys: [.space, .return, .downArrow]) { _ in
            isOpen = true
            return .handled
        }
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(invalid || rejectedDraft ? theme.destructive : Color.clear, lineWidth: 1)
        )
        .accessibilityLabel(Text(verbatim: accessibilityName ?? placeholder))
        .accessibilityValue(Text(verbatim: Self.spokenValue(day: shown, placeholder: placeholder, rejection: rejection)))
        .help(rejection ?? "")
        .onChange(of: day) { rejectedDraft = false }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VisionDatePopover(
                day: day, allowClear: allowClear, clearLabel: clearLabel ?? strings.t(.commonClear),
                settings: settings, strings: strings, calendar: calendar,
                onChange: { next in
                    rejectedDraft = false
                    onChange(next)
                },
                close: { isOpen = false },
                onRejectedOnClose: { rejectedDraft = true }
            )
            .environment(\.visionTheme, theme)
        }
    }
}

/// The popover of `VisionDateField`: Return or leaving the typed field commits a day in
/// exactly the app format, else shows `datePicker.invalidFormat`.
struct VisionDatePopover: View {
    let day: PlannedDay?
    let allowClear: Bool
    let clearLabel: String
    let settings: NativeAppSettings
    let strings: any Localizing
    let calendar: Calendar
    let onChange: (PlannedDay?) -> Void
    let close: () -> Void
    /// Closing the popover with a draft that does not parse keeps the previous day; the field
    /// then marks itself so the dropped entry is not silent.
    var onRejectedOnClose: () -> Void = {}
    @State var draft: String
    @State var inputError = false
    @FocusState private var inputFocused: Bool
    @FocusState private var calendarFocused: Bool
    @Environment(\.visionTheme) var theme

    init(
        day: PlannedDay?, allowClear: Bool, clearLabel: String, settings: NativeAppSettings, strings: any Localizing,
        calendar: Calendar, onChange: @escaping (PlannedDay?) -> Void, close: @escaping () -> Void,
        onRejectedOnClose: @escaping () -> Void = {}
    ) {
        self.onRejectedOnClose = onRejectedOnClose
        self.day = day
        self.allowClear = allowClear
        self.clearLabel = clearLabel
        self.settings = settings
        self.strings = strings
        self.calendar = calendar
        self.onChange = onChange
        self.close = close
        _draft = State(initialValue: day.map { $0.text(format: settings.dateFormat) } ?? "")
    }

    private var format: AppDateFormat { settings.dateFormat }

    private var formatted: String { day.map { $0.text(format: format) } ?? "" }

    private var invalidMessage: String { strings.t(.datePickerInvalidFormat, ["format": format.rawValue]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.datePickerInputLabel, ["format": format.rawValue]))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                TextField(format.rawValue, text: $draft)
                    .textFieldStyle(.vision)
                    .focused($inputFocused)
                    .onSubmit { commitDraft() }
                    .onKeyPress(.downArrow) {
                        calendarFocused = true
                        return .handled
                    }
                    .onChange(of: draft) {
                        if inputError { inputError = false }
                    }
                    .onChange(of: inputFocused) { _, focused in
                        if !focused { commitDraft() }
                    }
                    .accessibilityLabel(strings.t(.datePickerInputLabel, ["format": format.rawValue]))
                    .accessibilityHint(Text(verbatim: inputError ? invalidMessage : ""))
                if inputError {
                    Text(invalidMessage)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                        .accessibilityAddTraits(.isStaticText)
                        // The message is not where VoiceOver's cursor is (the field keeps focus).
                        .task { AccessibilityNotification.Announcement(invalidMessage).post() }
                }
            }
            .padding(12)
            Divider()
            // The web Calendar (react-day-picker): month caption with chevrons, weekday row,
            // 32 pt day cells, primary fill for the chosen day, a tint for today. The system
            // graphical DatePicker drew a small boxed grid that read as an AppKit control.
            VisionCalendarGrid(
                selected: day, calendar: calendar, firstWeekday: settings.startOfWeek.firstWeekday,
                locale: LanguageLocale.locale(strings.language), keyboard: $calendarFocused,
                previousLabel: strings.t(.commonPrevious), nextLabel: strings.t(.commonNext),
                monthLabel: strings.t(.datePickerMonth), yearLabel: strings.t(.datePickerYear),
                onSelect: select
            )
            .padding(12)
            Divider()
            Button {
                select(PlannedDay(Date(), calendar: calendar))
            } label: {
                Label(strings.t(.addTxnDateToday), systemImage: "calendar.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(10)
            if allowClear && day != nil {
                Divider()
                Button {
                    inputError = false
                    draft = ""
                    onChange(nil)
                    close()
                } label: {
                    Label(clearLabel, systemImage: "xmark")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(theme.secondaryLabel)
                .padding(10)
            }
        }
        .frame(width: 280)
        .onExitCommand {
            draft = formatted
            close()
        }
        .onDisappear {
            // Closing the popover leaves the typed field like a blur.
            if draft != formatted && !draft.isEmpty {
                if !commitDraft() { onRejectedOnClose() }
            }
        }
    }

    /// Commits the typed draft; `false` when it could not be read (the error then shows).
    @discardableResult private func commitDraft() -> Bool {
        switch AppDateInput.commit(draft, current: day, format: format, allowClear: allowClear) {
        case .keep:
            inputError = false
            draft = formatted
        case .clear:
            inputError = false
            draft = ""
            onChange(nil)
        case .set(let parsed):
            inputError = false
            draft = parsed.text(format: format)
            onChange(parsed)
        case .invalid:
            inputError = true
            return false
        }
        return true
    }

    private func select(_ picked: PlannedDay) {
        inputError = false
        draft = picked.text(format: format)
        onChange(picked)
        close()
    }
}

/// A month grid of day buttons in the screen theme, starting on the week day the
/// `AppSettings.startOfWeek` preference picks (monday by default, like the web `DatePicker`).
/// The days are one Tab stop: the arrow keys go to a day, Page Up and Page Down to another month
/// (with ⌥ another year), Home and End to the ends of the week, and Return or Space chooses.
struct VisionCalendarGrid: View {
    let selected: PlannedDay?
    let calendar: Calendar
    let firstWeekday: Int
    let locale: Locale
    let previousLabel: String
    let nextLabel: String
    var monthLabel = ""
    var yearLabel = ""
    let onSelect: (PlannedDay) -> Void
    @State private var month: Date
    /// The day the arrow keys are on.
    @State private var cursor: PlannedDay
    private let keyboard: FocusState<Bool>.Binding
    @Environment(\.visionTheme) private var theme

    /// `keyboard` is true while the arrow keys move through the days.
    init(
        selected: PlannedDay?, calendar: Calendar, firstWeekday: Int, locale: Locale,
        keyboard: FocusState<Bool>.Binding,
        previousLabel: String, nextLabel: String, monthLabel: String = "", yearLabel: String = "",
        onSelect: @escaping (PlannedDay) -> Void
    ) {
        self.keyboard = keyboard
        self.monthLabel = monthLabel
        self.yearLabel = yearLabel
        self.selected = selected
        self.calendar = calendar
        self.firstWeekday = VisionCalendarGrid.normalWeekday(firstWeekday, calendar: calendar)
        self.locale = locale
        self.previousLabel = previousLabel
        self.nextLabel = nextLabel
        self.onSelect = onSelect
        let anchor = selected?.date(calendar: calendar) ?? Date()
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor
        _month = State(initialValue: start)
        _cursor = State(initialValue: PlannedDay(anchor, calendar: calendar))
    }

    private static let cell: CGFloat = 32

    var body: some View {
        let days = gridDays
        let today = PlannedDay(Date(), calendar: calendar)
        VStack(spacing: 6) {
            HStack {
                // react-day-picker's `captionLayout="dropdown"`: jump straight to a month and year.
                monthYearPickers
                Spacer()
                stepButton("chevron.left", label: previousLabel, by: -1)
                stepButton("chevron.right", label: nextLabel, by: 1)
            }
            .padding(.bottom, 4)
            HStack(spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.visionCaption.weight(.medium)).foregroundStyle(theme.tertiaryLabel)
                        .frame(width: Self.cell, height: 22)
                }
            }
            VStack(spacing: 6) {
                ForEach(0..<(days.count / 7), id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let date = days[week * 7 + weekday]
                            dayButton(date, today: today)
                        }
                    }
                }
            }
            .focusable()
            .focused(keyboard)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat], action: press)
            .onChange(of: cursor) { _, day in
                guard let date = day.date(calendar: calendar) else { return }
                AccessibilityNotification.Announcement(spokenDay(date)).post()
            }
        }
        .fixedSize()
        // A day typed in the field is the day the keyboard goes on from.
        .onChange(of: selected) { _, day in
            guard let day else { return }
            cursor = day
            show(year: day.year, month: day.month)
        }
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .return || press.key == .space {
            onSelect(reached)
            return .handled
        }
        guard press.modifiers.isDisjoint(with: [.command, .control]),
            let step = Self.step(press.key, byYear: press.modifiers.contains(.option))
        else { return .ignored }
        cursor = step.day(from: reached, calendar: calendar, firstWeekday: firstWeekday)
        show(year: cursor.year, month: cursor.month)
        return .handled
    }

    /// The day the keyboard is on: the first of the month on screen once the month buttons have
    /// left the last day behind.
    private var reached: PlannedDay {
        let shown = PlannedDay(month, calendar: calendar)
        return cursor.year == shown.year && cursor.month == shown.month ? cursor : shown
    }

    private static func step(_ key: SwiftUI.KeyEquivalent, byYear: Bool) -> CalendarStep? {
        if key == .leftArrow { return .days(-1) }
        if key == .rightArrow { return .days(1) }
        if key == .upArrow { return .weeks(-1) }
        if key == .downArrow { return .weeks(1) }
        if key == .pageUp { return byYear ? .years(-1) : .months(-1) }
        if key == .pageDown { return byYear ? .years(1) : .months(1) }
        if key == .home { return .weekStart }
        if key == .end { return .weekEnd }
        return nil
    }

    private func dayButton(_ date: Date, today: PlannedDay) -> some View {
        let day = PlannedDay(date, calendar: calendar)
        let isSelected = day == selected
        let isToday = day == today
        let inMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        return Button {
            onSelect(day)
        } label: {
            Text(String(day.day))
                .font(.visionCallout.weight(isSelected || isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(
                    isSelected ? theme.primaryForeground : inMonth ? theme.foreground : theme.tertiaryLabel
                )
                .frame(width: Self.cell, height: Self.cell)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.chip + 2, style: .continuous)
                        .fill(isSelected ? theme.primary : isToday ? theme.primary.opacity(0.14) : .clear)
                )
                .visionFocusRing(
                    keyboard.wrappedValue && inMonth && day == reached, cornerRadius: DesignTokens.Radius.chip + 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(spokenDay(date))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func spokenDay(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale))
    }

    private func stepButton(_ symbol: String, label: String, by months: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: months, to: month) { month = next }
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.secondaryLabel)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous)
                        .strokeBorder(Color(token: theme.palette.input, opacity: 0.7), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var monthYearPickers: some View {
        let components = calendar.dateComponents([.year, .month], from: month)
        let shownYear = components.year ?? 2000
        let years = Self.yearRange(
            selectedYear: selected?.year, shownYear: shownYear,
            currentYear: calendar.component(.year, from: Date()))
        var names = calendar
        names.locale = locale
        let monthNames = names.standaloneMonthSymbols
        return HStack(spacing: 4) {
            Picker(
                monthLabel,
                selection: Binding(
                    get: { components.month ?? 1 },
                    set: { show(year: shownYear, month: $0) })
            ) {
                ForEach(Array(monthNames.enumerated()), id: \.offset) { index, name in
                    Text(name.capitalized(with: locale)).tag(index + 1)
                }
            }
            .accessibilityLabel(monthLabel)
            Picker(
                yearLabel,
                selection: Binding(
                    get: { shownYear },
                    set: { show(year: $0, month: components.month ?? 1) })
            ) {
                ForEach(Array(years), id: \.self) { year in Text(verbatim: String(year)).tag(year) }
            }
            .accessibilityLabel(yearLabel)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .font(.visionBody.weight(.semibold))
    }

    private func show(year: Int, month number: Int) {
        if let next = calendar.date(from: DateComponents(year: year, month: number, day: 1)) { month = next }
    }

    /// The web `DatePicker`'s dropdown range: 100 years back to 20 ahead, widened to the chosen
    /// day's year and the year on screen.
    static func yearRange(selectedYear: Int?, shownYear: Int, currentYear: Int) -> ClosedRange<Int> {
        let start = min(currentYear - 100, selectedYear ?? currentYear, shownYear)
        let end = max(currentYear + 20, selectedYear ?? currentYear, shownYear)
        return start...end
    }

    var weekdaySymbols: [String] {
        VisionCalendarGrid.weekdaySymbolRow(calendar: calendar, locale: locale, firstWeekday: firstWeekday)
    }

    var gridDays: [Date] {
        VisionCalendarGrid.gridDays(
            from: month, in: calendar, firstWeekday: firstWeekday
        )
    }

    /// `1` (sunday) ... `7` (saturday); a value outside the range keeps the calendar's own
    /// first weekday, so an unknown setting never draws a grid whose lead is wrong.
    static func normalWeekday(_ weekday: Int, calendar: Calendar) -> Int {
        (1...7).contains(weekday) ? weekday : calendar.firstWeekday
    }

    /// The setting's weekday: sunday starts on `1`, everything else (monday, and unknown
    /// values, which the web schema normalizes to monday) on `2`.
    nonisolated static func weekday(from setting: StartOfWeek) -> Int {
        setting == .sunday ? 1 : 2
    }

    /// Weekday names rotated so index 0 is the chosen first weekday.
    static func rotatedSymbols(_ symbols: [String], firstWeekday: Int) -> [String] {
        guard symbols.count == 7 else { return symbols }
        let first = normalWeekday(firstWeekday, calendar: Calendar(identifier: .gregorian)) - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// The weekday row the grid draws: localized, rotated to the chosen week day, two letters.
    static func weekdaySymbolRow(calendar: Calendar, locale: Locale, firstWeekday: Int) -> [String] {
        var formatter = calendar
        formatter.locale = locale
        return rotatedSymbols(formatter.shortWeekdaySymbols, firstWeekday: firstWeekday)
            .map { String($0.prefix(2)) }
    }

    /// The date of the grid's top-left cell: the first chosen-weekday on or before the 1st.
    static func gridStart(_ month: Date, in calendar: Calendar, firstWeekday: Int) -> Date? {
        let start = normalWeekday(firstWeekday, calendar: calendar)
        let weekday = calendar.component(.weekday, from: month)
        let lead = (weekday - start + 7) % 7
        return calendar.date(byAdding: .day, value: -lead, to: month)
    }

    /// Six weeks from the chosen week day on or before the 1st, so the grid never jumps height.
    static func gridDays(from month: Date, in calendar: Calendar, firstWeekday: Int) -> [Date] {
        guard let start = gridStart(month, in: calendar, firstWeekday: firstWeekday) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

extension StartOfWeek {
    /// `1` for sunday, `2` otherwise — the calendar's weekday for the grids the web
    /// `DatePicker` draws from `weekStartsOnFromSetting`.
    var firstWeekday: Int { VisionCalendarGrid.weekday(from: self) }
}

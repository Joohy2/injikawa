$script:scheduleFile = Join-Path $PSScriptRoot 'Schedule.json'
$script:scheduleWritable = $true
$script:scheduleData = [pscustomobject]@{ events = @(); goal = $null }
$script:scheduleDay = [DateTime]::Today
$script:scheduleMonth = $script:scheduleDay.AddDays(1 - $script:scheduleDay.Day)
$scheduleCulture = [Globalization.CultureInfo]::GetCultureInfo('ko-KR')

function Read-Schedule {
    if (-not [IO.File]::Exists($script:scheduleFile)) { return }
    try {
        $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($script:scheduleFile))
        if ($null -eq $data -or -not $data.PSObject.Properties['events']) { throw 'Missing schedule data' }
        $ids = @{}
        foreach ($entry in $data.events) {
            if (-not $entry -or -not $entry.id -or $ids.ContainsKey($entry.id) -or -not $entry.title -or $entry.kind -notin 'meeting','important','event') { throw 'Invalid event' }
            $ids[$entry.id] = $true
            [void][DateTime]::ParseExact($entry.date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
            if ($entry.time) { [void][DateTime]::ParseExact($entry.time, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture) }
        }
        if ($data.goal -and (-not $data.goal.title -or $data.goal.percent -notin (0..100))) { throw 'Invalid goal' }
        $script:scheduleData = $data
    } catch { $script:scheduleWritable = $false }
}

function Save-Schedule($Data) {
    if (-not $script:scheduleWritable) { throw '기존 일정 파일을 읽지 못했어. 원본은 그대로 있어.' }
    $temp = $script:scheduleFile + '.tmp'
    try {
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Data -Depth 5), [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($script:scheduleFile)) { [IO.File]::Replace($temp, $script:scheduleFile, [NullString]::Value) }
        else { [IO.File]::Move($temp, $script:scheduleFile) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
    $script:scheduleData = $Data
}

function Get-ScheduleEntries {
    if ($googleSync -and $googleSwitch.IsChecked -and $googleSync.Month -eq $script:scheduleMonth) {
        foreach ($external in $googleSync.Events) { $external }
    }
    foreach ($entry in $script:scheduleData.events) {
        if ($entry) { $entry }
    }
    foreach ($task in $script:tasks) {
        $local = if ($task.dueUtc) { [DateTimeOffset]::Parse([string]$task.dueUtc).LocalDateTime }
        $planned = [string]$task.plannedDate
        if ($planned -notmatch '^\d{4}-\d{2}-\d{2}$' -and -not $local) { continue }
        $date = if ($planned -match '^\d{4}-\d{2}-\d{2}$') { $planned } else { $local.ToString('yyyy-MM-dd', $scheduleCulture) }
        $reminderDate = if ($local) { $local.ToString('yyyy-MM-dd', $scheduleCulture) }
        [pscustomobject]@{
            id = $task.id
            title = Get-TaskDisplayTitle $task.title
            date = $date
            time = if ($local -and $date -eq $reminderDate) { $local.ToString('HH:mm', $scheduleCulture) } else { '' }
            kind = if ($task.important) { 'important' } else { 'task' }
            done = [bool]$task.done
            task = $true
        }
        if ($local -and $date -ne $reminderDate -and -not $task.done) {
            [pscustomobject]@{
                id = $task.id; title = '알림 · ' + (Get-TaskDisplayTitle $task.title); date = $reminderDate
                time = $local.ToString('HH:mm', $scheduleCulture)
                kind = if ($task.important) { 'important' } else { 'task' }
                task = $true
            }
        }
    }
}

function Get-ScheduleAccent([string]$Kind) {
    switch ($Kind) {
        'google' { return '#4A88E7' }
        'meeting' { return '#B59AD6' }
        'important' { return '#F18B71' }
        'task' { return '#8C9EDA' }
        default { return '#EAB65A' }
    }
}

function New-ScheduleLabel([string]$Text, [string]$Color, [double]$Size) {
    $label = [Windows.Controls.TextBlock]::new()
    $label.Text = $Text
    $label.Foreground = $scheduleBrush.ConvertFromString($Color)
    $label.FontSize = $Size
    $label.TextTrimming = 'CharacterEllipsis'
    $label.FontWeight = 'Normal'
    $label
}

function Show-ScheduleEntry($Entry) {
    if ($Entry.google) {
        try { Open-GoogleEvent $Entry } catch { Set-GoogleStatus '브라우저를 열 수 없어.' }
        return
    }
    if ($Entry.task) {
        Open-TaskDetails $Entry.id
    } else { Show-ScheduleEditor $Entry }
}

function Add-TaskCalendarMenu($Button, $Entry) {
    if (-not $Entry.task) { return }
    $edit = [Windows.Controls.MenuItem]::new()
    $edit.Header = '달력 날짜 변경'
    $edit.Tag = $Entry.id
    $edit.Add_Click({
        param($item, $event)
        $task = $script:tasks | Where-Object id -eq $item.Tag | Select-Object -First 1
        if ($task) { Show-ScheduleEditor -Task $task }
    })
    $menu = [Windows.Controls.ContextMenu]::new()
    [void]$menu.Items.Add($edit)
    $Button.ContextMenu = $menu
    $Button.ToolTip = $Entry.title + ' · 우클릭으로 달력 날짜 변경'
}

function Set-TaskCalendarDate([string]$Id, [string]$Date) {
    if (-not ($script:tasks | Where-Object id -eq $Id)) { throw '이 할 일을 찾을 수 없어.' }
    if ($Date) { [void][DateTime]::ParseExact($Date, 'yyyy-MM-dd', $scheduleCulture) }
    $next = foreach ($task in $script:tasks) {
        if ($task.id -eq $Id) {
            $task = $task.PSObject.Copy()
            $task | Add-Member -NotePropertyName plannedDate -NotePropertyValue $Date -Force
        }
        $task
    }
    Save-Tasks @($next)
    Render-Tasks
}

function Render-ScheduleList($Panel, [object[]]$Entries, [string]$Empty, [switch]$IncludeDate) {
    $Panel.Children.Clear()
    if (-not $Entries.Count) {
        [void]$Panel.Children.Add((New-ScheduleLabel $Empty '#73747B' 12))
        return
    }
    foreach ($entry in $Entries) {
        $when = if ($IncludeDate) { ([DateTime]::ParseExact($entry.date, 'yyyy-MM-dd', $scheduleCulture)).ToString('M월 d일 ', $scheduleCulture) } else { '' }
        $when += if ($entry.time) { $entry.time } elseif ($entry.task) { if ($entry.done) { '완료' } else { '할 일' } } else { '종일' }
        $row = [Windows.Controls.DockPanel]::new()
        $timeLabel = New-ScheduleLabel $when '#74757D' 11
        $timeLabel.VerticalAlignment = 'Center'
        $timeLabel.Margin = [Windows.Thickness]::new(0,0,9,0)
        [void]$row.Children.Add($timeLabel)
        $marker = [Windows.Controls.Border]::new()
        $marker.Width = 3
        $marker.Height = 16
        $marker.Margin = [Windows.Thickness]::new(0,0,7,0)
        $marker.Background = $scheduleBrush.ConvertFromString((Get-ScheduleAccent $entry.kind))
        [void]$row.Children.Add($marker)
        $text = New-ScheduleLabel $entry.title '#34353C' 12
        $text.VerticalAlignment = 'Center'
        [void]$row.Children.Add($text)
        if ($entry.done) { $text.TextDecorations = [Windows.TextDecorations]::Strikethrough }
        $button = [Windows.Controls.Button]::new()
        $button.Style = $scheduleView.Resources['ScheduleEntryButton']
        $button.Content = $row
        $button.Tag = $entry
        $button.ToolTip = if ($entry.google) { "Google 캘린더에서 열기 · $when $($entry.title)" } else { "$when $($entry.title)" }
        $button.Background = [Windows.Media.Brushes]::Transparent
        $button.BorderThickness = [Windows.Thickness]::new(0,0,0,1)
        $button.BorderBrush = $scheduleBrush.ConvertFromString('#F0F0EF')
        Add-TaskCalendarMenu $button $entry
        $button.Add_Click({ param($button, $event) Show-ScheduleEntry $button.Tag; Render-Schedule })
        [void]$Panel.Children.Add($button)
    }
}

function Render-Schedule {
    $dateKey = $script:scheduleDay.ToString('yyyy-MM-dd', $scheduleCulture)
    $today = [DateTime]::Today
    $todayKey = $today.ToString('yyyy-MM-dd', $scheduleCulture)
    $title = $scheduleView.FindName('ScheduleMonth')
    $title.Text = $script:scheduleMonth.ToString('yyyy년 M월', $scheduleCulture)
    $scheduleView.FindName('ScheduleDate').Text = $script:scheduleDay.ToString('M월 d일 dddd', $scheduleCulture)
    $taskOrder = @{}
    foreach ($task in $script:tasks) { $taskOrder[$task.id] = $taskOrder.Count }
    $entries = @(Get-ScheduleEntries | Sort-Object date, time, @{ Expression = { if ($_.task) { $taskOrder[$_.id] } else { -1 } } }, title)
    $byDay = @{}
    foreach ($entry in $entries) {
        if (-not $byDay.ContainsKey($entry.date)) { $byDay[$entry.date] = [Collections.Generic.List[object]]::new() }
        $byDay[$entry.date].Add($entry)
    }
    $cells = $scheduleView.FindName('ScheduleCells')
    $cells.Children.Clear()
    $first = $script:scheduleMonth.AddDays(-[int]$script:scheduleMonth.DayOfWeek)
    $weeks = [int][Math]::Ceiling(([int]$script:scheduleMonth.DayOfWeek + [DateTime]::DaysInMonth($script:scheduleMonth.Year, $script:scheduleMonth.Month)) / 7.0)
    $cells.Rows = $weeks
    $room = Get-ScheduleCapacity $weeks
    for ($index = 0; $index -lt (7 * $weeks); $index++) {
        $day = $first.AddDays($index)
        $key = $day.ToString('yyyy-MM-dd', $scheduleCulture)
        $dayEntries = $byDay[$key]
        $tile = [Windows.Controls.Grid]::new()
        $tile.ClipToBounds = $true
        $button = [Windows.Controls.Button]::new()
        $button.Style = $scheduleView.Resources['ScheduleDayButton']
        $button.Tag = $day
        $button.Background = $scheduleBrush.ConvertFromString($(if ($key -eq $dateKey) { '#F7F9FF' } elseif ($day.Month -ne $script:scheduleMonth.Month) { '#FAFAF8' } else { '#FFFFFF' }))
        $button.BorderBrush = $scheduleBrush.ConvertFromString('#EFEFEB')
        if ($key -eq $dateKey) {
            $button.BorderThickness = [Windows.Thickness]::new(1)
            $button.BorderBrush = $scheduleBrush.ConvertFromString('#D5DEF9')
        }
        $button.ToolTip = '일정 추가 · ' + $day.ToString('M월 d일', $scheduleCulture)
        [Windows.Automation.AutomationProperties]::SetName($button, ('{0} 일정 추가, 등록 {1}개' -f $day.ToString('M월 d일', $scheduleCulture), $dayEntries.Count))
        $content = [Windows.Controls.StackPanel]::new()
        $foreground = if ($day.Month -ne $script:scheduleMonth.Month) { '#A7A8AD' } elseif ($key -eq $todayKey) { '#505C99' } elseif ($day.DayOfWeek -eq 'Sunday') { '#AF6459' } else { '#303138' }
        $number = New-ScheduleLabel ([string]$day.Day) $foreground 13
        $number.HorizontalAlignment = 'Center'
        $badge = [Windows.Controls.Border]::new()
        $badge.Width = 24
        $badge.Height = 24
        $badge.CornerRadius = [Windows.CornerRadius]::new(12)
        $badge.HorizontalAlignment = 'Left'
        $number.VerticalAlignment = 'Center'
        if ($key -eq $todayKey) {
            $badge.Background = $scheduleBrush.ConvertFromString('#DFE6FF')
            $number.Foreground = $scheduleBrush.ConvertFromString('#405289')
        }
        if ($key -eq $todayKey -or $key -eq $dateKey) { $number.FontWeight = 'Bold' }
        $badge.Child = $number
        $button.Content = $badge
        $button.Add_Click({
            param($button, $event)
            Set-ScheduleDay $button.Tag
            Show-ScheduleEditor
        })
        [void]$tile.Children.Add($button)
        $content.Margin = [Windows.Thickness]::new(5, 29, 5, 2)
        $content.VerticalAlignment = 'Top'
        $shown = if ($dayEntries.Count -gt $room) { [Math]::Max(0, [int]$room - 1) } else { [int]$room }
        foreach ($entry in ($dayEntries | Select-Object -First $shown)) {
            $chip = [Windows.Controls.Button]::new()
            $chip.Style = $scheduleView.Resources['ScheduleChipButton']
            $chip.BorderThickness = [Windows.Thickness]::new(3,0,0,0)
            $chip.BorderBrush = $scheduleBrush.ConvertFromString((Get-ScheduleAccent $entry.kind))
            $chip.Background = $scheduleBrush.ConvertFromString('#F8F8F8')
            $text = New-ScheduleLabel $entry.title '#383941' 11
            if ($entry.done) { $text.TextDecorations = [Windows.TextDecorations]::Strikethrough }
            $chip.Content = $text
            $chip.Tag = @{ Entry = $entry; Day = $day }
            $chip.ToolTip = if ($entry.google) { "Google 캘린더에서 열기 · $($entry.time) $($entry.title)" } else { $entry.title }
            Add-TaskCalendarMenu $chip $entry
            $chip.Add_Click({
                param($chip, $event)
                $event.Handled = $true
                Set-ScheduleDay $chip.Tag.Day
                Show-ScheduleEntry $chip.Tag.Entry
                Render-Schedule
            })
            [void]$content.Children.Add($chip)
        }
        if ($dayEntries.Count -gt $shown) {
            $more = [Windows.Controls.Button]::new()
            $more.Style = $scheduleView.Resources['ScheduleChipButton']
            $more.Content = New-ScheduleLabel ('+' + ($dayEntries.Count - $shown)) '#555760' 10
            $more.ToolTip = '이 날짜의 전체 일정 보기'
            $more.Tag = $day
            $more.Add_Click({
                param($more, $event)
                $event.Handled = $true
                Set-ScheduleDay $more.Tag
                $scheduleView.FindName('ScheduleDate').BringIntoView()
            })
            [void]$content.Children.Add($more)
        }
        [void]$tile.Children.Add($content)
        Enable-CalendarDrop $tile $day
        [void]$cells.Children.Add($tile)
    }
    Render-ScheduleList ($scheduleView.FindName('ScheduleDayEntries')) @($byDay[$dateKey] | Where-Object { $_ }) '등록된 일정이 없어.'
    $nowKey = (Get-Date).ToString('yyyy-MM-dd HH:mm', $scheduleCulture)
    $upcoming = @($entries | Where-Object {
        if ($_.task) { return $false }
        if ($_.time) { "$($_.date) $($_.time)" -ge $nowKey } else { $_.date -ge $todayKey }
    })
    $taskAlerts = foreach ($task in $script:tasks) {
        if (-not $task.done -and $task.important -and $task.dueUtc) {
            $time = [DateTimeOffset]::Parse([string]$task.dueUtc).LocalDateTime
            if ($time.ToString('yyyy-MM-dd HH:mm', $scheduleCulture) -ge $nowKey) {
                [pscustomobject]@{ id = $task.id; title = Get-TaskDisplayTitle $task.title; kind = 'important'; task = $true; date = $time.ToString('yyyy-MM-dd', $scheduleCulture); time = $time.ToString('HH:mm', $scheduleCulture) }
            }
        }
    }
    $important = @($upcoming | Where-Object kind -eq 'important') + @($taskAlerts | Where-Object { $_ })
    Render-ScheduleList ($scheduleView.FindName('ScheduleImportant')) @($important | Sort-Object date, time | Select-Object -First 4) '예정된 중요 알림이 없어.' -IncludeDate
    Render-ScheduleList ($scheduleView.FindName('ScheduleMeetings')) @($upcoming | Where-Object { $_.kind -eq 'meeting' -or $_.meeting } | Select-Object -First 4) '예정된 회의가 없어.' -IncludeDate
    $goal = $script:scheduleData.goal
    $scheduleView.FindName('GoalName').Text = if ($goal) { $goal.title } else { '목표를 설정해 봐.' }
    $scheduleView.FindName('GoalPercent').Text = if ($goal) { "$($goal.percent)%" } else { '—' }
    $scheduleView.FindName('GoalProgress').Value = if ($goal) { [double]$goal.percent } else { 0 }
}

function Set-ScheduleDay([DateTime]$Day) {
    $script:scheduleDay = $Day.Date
    $script:scheduleMonth = $Day.Date.AddDays(1 - $Day.Day)
    if ($googleSync -and $googleSync.Month -ne $script:scheduleMonth) { Reset-GoogleView }
    Render-Schedule
}

function Enable-CalendarDrop($Tile, $Day) {
    $Tile.AllowDrop = $true
    $Tile.Tag = $Day
    $Tile.Add_PreviewDragOver({
        param($cell, $event)
        $event.Handled = $true
        $event.Effects = [Windows.DragDropEffects]::None
        if (-not $event.Data.GetDataPresent($taskDragFormat)) { return }
        $event.Effects = [Windows.DragDropEffects]::Move
        $cell.Children[0].Background = $scheduleBrush.ConvertFromString('#DFE6FF')
    })
    $Tile.Add_DragLeave({ param($cell,$event) $cell.Children[0].Background = $cell.DataContext })
    $Tile.DataContext = $Tile.Children[0].Background
    $Tile.Add_PreviewDrop({
        param($cell, $event)
        $cell.Children[0].Background = $cell.DataContext
        $event.Handled = $true
        if (-not $event.Data.GetDataPresent($taskDragFormat)) { return }
        $id = [string]$event.Data.GetData($taskDragFormat)
        try {
            Set-TaskCalendarDate $id ($cell.Tag.ToString('yyyy-MM-dd', $scheduleCulture))
            $taskStatus.Text = ''
            Set-ScheduleDay $cell.Tag
        } catch { $taskStatus.Text = '날짜를 저장하지 못했어. ' + $_.Exception.Message }
    })
}

function Move-SummaryCard([string]$SourceName, [string]$TargetName) {
    $panel = $scheduleView.FindName('SummaryStrip')
    $source = $scheduleView.FindName($SourceName)
    $target = $scheduleView.FindName($TargetName)
    if ($source -eq $target -or -not $panel.Children.Contains($source) -or -not $panel.Children.Contains($target)) { return }
    $index = $panel.Children.IndexOf($target)
    $panel.Children.Remove($source)
    $panel.Children.Insert($index, $source)
    $script:summaryOrder = @($panel.Children | ForEach-Object Name)
    Save-Appearance
}

function Initialize-SummaryStrip {
    $panel = $scheduleView.FindName('SummaryStrip')
    $cards = @($panel.Children)
    $names = @($cards | ForEach-Object Name)
    if ($script:summaryOrder.Count -eq $cards.Count -and
        @($script:summaryOrder | Where-Object { $_ -in $names } | Select-Object -Unique).Count -eq $cards.Count) {
        $panel.Children.Clear()
        foreach ($name in $script:summaryOrder) { [void]$panel.Children.Add($scheduleView.FindName($name)) }
    }
    foreach ($card in $cards) {
        $card.AllowDrop = $true
        $grip = $scheduleView.FindName($card.Name + 'Grip')
        $grip.Tag = $card.Name
        $grip.Add_PreviewMouseLeftButtonDown({ param($g,$e) $g.DataContext = $e.GetPosition($g); [void]$g.CaptureMouse() })
        $grip.Add_PreviewMouseLeftButtonUp({ param($g,$e) $g.ReleaseMouseCapture() })
        $grip.Add_MouseMove({
            param($g,$e)
            if (-not $g.IsMouseCaptured -or $e.LeftButton -ne 'Pressed') { return }
            $current = $e.GetPosition($g)
            if ([Math]::Abs($current.X - $g.DataContext.X) -lt 5 -and [Math]::Abs($current.Y - $g.DataContext.Y) -lt 5) { return }
            $g.ReleaseMouseCapture()
            $data = [Windows.DataObject]::new('Injikawa.Summary', [string]$g.Tag)
            [void][Windows.DragDrop]::DoDragDrop($g, $data, [Windows.DragDropEffects]::Move)
        })
        $card.Add_DragOver({
            param($c,$e)
            $e.Handled = $true
            $e.Effects = [Windows.DragDropEffects]::None
            if ($e.Data.GetDataPresent('Injikawa.Summary')) {
                $c.BorderBrush = $scheduleBrush.ConvertFromString('#93A2DC')
                $e.Effects = [Windows.DragDropEffects]::Move
            }
        })
        $card.Add_DragLeave({ param($c,$e) $c.ClearValue([Windows.Controls.Border]::BorderBrushProperty) })
        $card.Add_Drop({
            param($c,$e)
            $c.ClearValue([Windows.Controls.Border]::BorderBrushProperty)
            $e.Handled = $true
            if ($e.Data.GetDataPresent('Injikawa.Summary')) {
                Move-SummaryCard ([string]$e.Data.GetData('Injikawa.Summary')) $c.Name
            }
        })
    }
}

function Get-ScheduleCapacity([int]$Weeks) {
    if (-not $script:scheduleWide) { return 1 }
    $rowHeight = ($scheduleView.FindName('MainRow').Height.Value - 128) / [Math]::Max(1, $Weeks)
    return [Math]::Max(1, [int][Math]::Floor(($rowHeight - 31) / 18))
}

function Set-ScheduleLayout([double]$Width) {
    $wide = $Width -ge 810
    $strip = $scheduleView.FindName('SummaryStrip')
    $strip.Columns = if ($wide) { 4 } elseif ($Width -ge 475) { 2 } else { 1 }
    $strip.Height = 106 * (4 / $strip.Columns)
    $height = $scheduleView.ActualHeight
    $scheduleView.FindName('MainRow').Height = [Windows.GridLength]::new($(if ($wide) { [Math]::Max(460.0, $height - 120) } else { [Math]::Max(364.0,[Math]::Min(450.0,$height * 0.56)) }))
    if ($wide) { $scheduleView.FindName('AsideColumn').Width = [Windows.GridLength]::new([Math]::Min(425.0, [Math]::Max(320.0, $Width * 0.34))) }
    $bucket = Get-ScheduleCapacity $scheduleView.FindName('ScheduleCells').Rows
    if ($script:scheduleWide -eq $wide -and $script:scheduleLayoutReady -and $bucket -eq $script:scheduleBucket) { return }
    $script:scheduleBucket = $bucket
    $script:scheduleWide = $wide
    $script:scheduleLayoutReady = $true
    $calendar = $scheduleView.FindName('CalendarCard')
    if (-not $wide) { $scheduleView.FindName('AsideColumn').Width = [Windows.GridLength]::new(1, 'Star') }
    $scheduleView.FindName('CalendarColumn').Width = if ($wide) { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::new(0) }
    [Windows.Controls.Grid]::SetColumn($calendar, [int]$wide)
    [Windows.Controls.Grid]::SetRow($calendar, [int](-not $wide))
    $calendar.Margin = if ($wide) { [Windows.Thickness]::new(12, 0, 0, 0) } else { [Windows.Thickness]::new(0, 12, 0, 0) }
    $calendar.MinHeight = if ($wide) { 0 } else { 428 }
    Render-Schedule
}

function New-ScheduleEditor($Entry, [switch]$Goal, $Task) {
    $dialog = New-Window $scheduleEditorMarkup
    $dialog.FindName('EditorDate').Style = $chat.Resources['TaskDateField']
    $dialog.Tag = @{ Entry = $Entry; Goal = $Goal.IsPresent; Task = $Task }
    $dialog.FindName('EditorHeading').Text = if ($Goal) { '현재 목표' } elseif ($Task) { '할 일 날짜 지정' } elseif ($Entry) { '일정 수정' } else { '일정 추가하기' }
    $dialog.FindName('EditorTitle').Text = if ($Goal) { [string]$script:scheduleData.goal.title } elseif ($Task) { [string]$Task.title } else { [string]$Entry.title }
    $dialog.FindName('EditorTitle').IsReadOnly = [bool]$Task
    $dialog.FindName('EditorEvent').Visibility = if ($Goal) { 'Collapsed' } else { 'Visible' }
    $dialog.FindName('EditorExtras').Visibility = if ($Task) { 'Collapsed' } else { 'Visible' }
    $dialog.FindName('EditorTimeField').Visibility = if ($Task) { 'Collapsed' } else { 'Visible' }
    if ($Task) { $dialog.FindName('EditorTimeColumn').Width = [Windows.GridLength]::new(0) }
    $dialog.FindName('EditorGoal').Visibility = if ($Goal) { 'Visible' } else { 'Collapsed' }
    $dialog.FindName('EditorPercent').Text = if ($script:scheduleData.goal) { [string]$script:scheduleData.goal.percent } else { '0' }
    $dialog.FindName('EditorDate').SelectedDate = if ($Entry) { [DateTime]::ParseExact($Entry.date, 'yyyy-MM-dd', $scheduleCulture) } elseif ($Task.plannedDate) { [DateTime]::ParseExact($Task.plannedDate, 'yyyy-MM-dd', $scheduleCulture) } elseif ($Task.dueUtc) { [DateTimeOffset]::Parse([string]$Task.dueUtc).LocalDateTime.Date } else { $script:scheduleDay }
    $dialog.FindName('EditorTime').Text = [string]$Entry.time
    $dialog.FindName('EditorNotes').Text = [string]$Entry.notes
    foreach ($kind in $dialog.FindName('EditorKinds').Children) {
        $kind.IsChecked = $kind.Tag -eq $(if ($Entry) { $Entry.kind } else { 'event' })
    }
    $dialog.FindName('EditorDelete').Visibility = if ($Entry) { 'Visible' } else { 'Collapsed' }
    if ($Task.plannedDate) {
        $dialog.FindName('EditorDelete').Content = '지정 해제'
        $dialog.FindName('EditorDelete').Visibility = 'Visible'
    }
    $dialog.FindName('EditorClose').Add_Click({ param($button, $event) [Windows.Window]::GetWindow($button).Close() })
    $dialog.FindName('EditorHeader').Add_MouseLeftButtonDown({ param($header, $event) [Windows.Window]::GetWindow($header).DragMove() })
    $dialog.Add_ContentRendered({
        param($window, $event)
        if ($window.Tag.Task) { [void]$window.FindName('EditorDate').Focus() }
        else { [void]$window.FindName('EditorTitle').Focus() }
    })
    $dialog.FindName('EditorDelete').Add_Click({
        param($button, $event)
        $window = [Windows.Window]::GetWindow($button)
        try {
            if ($window.Tag.Task) { Set-TaskCalendarDate $window.Tag.Task.id '' }
            else {
                $confirm = [Windows.MessageBox]::Show($window, '이 일정을 삭제할까?', '일정 삭제', 'YesNo', 'Question')
                if ($confirm -ne [Windows.MessageBoxResult]::Yes) { return }
                Save-Schedule ([pscustomobject]@{ events = @($script:scheduleData.events | Where-Object id -ne $window.Tag.Entry.id); goal = $script:scheduleData.goal })
            }
            Render-Schedule
            $window.DialogResult = $true
        } catch { $window.FindName('EditorError').Text = $_.Exception.Message }
    })
    $googleDraft = $dialog.FindName('EditorGoogle')
    if (-not ($Entry -or $Goal -or $Task)) {
        $googleDraft.Visibility = 'Visible'
        $dialog.FindName('EditorSave').Content = 'PC에 저장'
    }
    $googleDraft.Add_Click({
        param($button,$event)
        $window = [Windows.Window]::GetWindow($button)
        $day = $window.FindName('EditorDate').SelectedDate
        $time = $window.FindName('EditorTime').Text.Trim()
        $name = $window.FindName('EditorTitle').Text.Trim()
        $notes = $window.FindName('EditorNotes').Text
        if (-not $day -or -not $name) { $window.FindName('EditorError').Text = '제목과 날짜를 확인해 줘.'; return }
        if ($time -and $time -notmatch '^(?:[01][0-9]|2[0-3]):[0-5][0-9]$') { $window.FindName('EditorError').Text = '시간은 09:30처럼 적어 줘.'; return }
        try {
            $url = Get-GoogleDraftUrl $day $time $name $notes
            if ($url.Length -gt 2000) { $window.FindName('EditorError').Text = '메모를 조금 줄인 뒤 다시 시도해 줘.'; return }
            Start-Process -FilePath $url
            Set-ScheduleDay $day
            if ($googleSwitch.IsChecked) {
                $googleSync.Next = [datetime]::UtcNow.AddMinutes(1)
                Set-GoogleStatus 'Google에서 저장 후 새로고침'
            }
            $window.DialogResult = $true
            $chat.Hide()
        } catch { $window.FindName('EditorError').Text = '브라우저를 열 수 없어.' }
    })
    $dialog.FindName('EditorSave').Add_Click({
        param($button, $event)
        $window = [Windows.Window]::GetWindow($button)
        try {
            $name = $window.FindName('EditorTitle').Text.Trim()
            if (-not $name) { throw '제목을 적어 줘.' }
            if ($window.Tag.Task) {
                $day = $window.FindName('EditorDate').SelectedDate
                if (-not $day) { throw '날짜를 골라 줘.' }
                Set-TaskCalendarDate $window.Tag.Task.id ($day.ToString('yyyy-MM-dd', $scheduleCulture))
                Set-ScheduleDay $day
            } elseif ($window.Tag.Goal) {
                $percent = 0
                if (-not [int]::TryParse($window.FindName('EditorPercent').Text, [ref]$percent) -or $percent -lt 0 -or $percent -gt 100) { throw '진행률은 0~100 사이의 숫자로 적어 줘.' }
                Save-Schedule ([pscustomobject]@{ events = @($script:scheduleData.events); goal = [pscustomobject]@{ title = $name; percent = $percent } })
                Render-Schedule
            } else {
                $day = $window.FindName('EditorDate').SelectedDate
                if (-not $day) { throw '날짜를 골라 줘.' }
                $time = $window.FindName('EditorTime').Text.Trim()
                if ($time -and $time -notmatch '^(?:[01][0-9]|2[0-3]):[0-5][0-9]$') { throw '시간은 09:30처럼 적거나 종일 일정이면 비워 둬.' }
                $id = if ($window.Tag.Entry) { $window.Tag.Entry.id } else { [guid]::NewGuid().ToString('n') }
                $kind = $window.FindName('EditorKinds').Children | Where-Object IsChecked | Select-Object -First 1
                $entry = [pscustomobject]@{
                    id = $id; title = $name; date = $day.ToString('yyyy-MM-dd', $scheduleCulture); time = $time
                    kind = $kind.Tag; notes = $window.FindName('EditorNotes').Text
                }
                $next = @($script:scheduleData.events | Where-Object id -ne $id) + @($entry)
                Save-Schedule ([pscustomobject]@{ events = $next; goal = $script:scheduleData.goal })
                Set-ScheduleDay $day
            }
            $window.DialogResult = $true
        } catch { $window.FindName('EditorError').Text = $_.Exception.Message }
    })
    $dialog
}

function Show-ScheduleEditor($Entry, [switch]$Goal, $Task) {
    $dialog = New-ScheduleEditor $Entry -Goal:$Goal -Task $Task
    $dialog.Owner = $chat
    [void]$dialog.ShowDialog()
}

$scheduleEditorMarkup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="400" SizeToContent="Height" ResizeMode="NoResize" WindowStyle="None" AllowsTransparency="True"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Background="Transparent" Foreground="#303138"
        FontFamily="Segoe UI, Malgun Gothic" FontSize="13" UseLayoutRounding="True" Title="인직카와 일정">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#F4F4F2"/><Setter Property="Foreground" Value="#505C99"/>
      <Setter Property="MinHeight" Value="32"/><Setter Property="Padding" Value="12,5"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="Surface" CornerRadius="5" Padding="{TemplateBinding Padding}" Background="{TemplateBinding Background}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Opacity" Value="0.78"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Surface" Property="BorderBrush" Value="#798BD0"/><Setter TargetName="Surface" Property="BorderThickness" Value="1"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#FCFCFB"/><Setter Property="BorderBrush" Value="#EAEAE8"/>
      <Setter Property="Padding" Value="9,6"/><Setter Property="MinHeight" Value="32"/>
    </Style>
    <Style TargetType="DatePicker"><Setter Property="MinHeight" Value="32"/><Setter Property="BorderBrush" Value="#E2E2DF"/></Style>
    <Style TargetType="RadioButton">
      <Setter Property="MinHeight" Value="31"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="ChoiceSurface" Background="#FAFAF8" BorderBrush="#EFEFEB" BorderThickness="1" CornerRadius="8" Padding="3">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="ChoiceSurface" Property="Background" Value="#E7EBFC"/><Setter TargetName="ChoiceSurface" Property="BorderBrush" Value="#AAB6EA"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ChoiceSurface" Property="BorderBrush" Value="#798BD0"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Border x:Name="Paper" BorderBrush="#E5E4DF" BorderThickness="1" CornerRadius="16" Padding="18">
  <StackPanel>
    <DockPanel Margin="0,0,0,13">
      <Button x:Name="EditorClose" DockPanel.Dock="Right" Content="×" Width="31" FontSize="17" Padding="0" AutomationProperties.Name="일정 창 닫기"/>
      <StackPanel x:Name="EditorHeader" Background="Transparent"><TextBlock Text="인직카와 일정" Foreground="#666872" FontSize="11" FontWeight="SemiBold"/><TextBlock x:Name="EditorHeading" FontSize="22" FontWeight="Bold" Margin="0,3,0,0"/></StackPanel>
    </DockPanel>
    <Border Background="White" BorderBrush="#EFEFEB" BorderThickness="1" CornerRadius="7" Padding="11">
    <StackPanel>
    <TextBlock Text="제목" FontWeight="SemiBold" Margin="0,0,0,5"/>
    <TextBox x:Name="EditorTitle" MaxLength="120" AutomationProperties.Name="제목"/>
    <StackPanel x:Name="EditorEvent">
      <Grid Margin="0,10,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition x:Name="EditorTimeColumn" Width="110"/></Grid.ColumnDefinitions>
        <StackPanel Margin="0,0,8,0"><TextBlock Text="날짜" FontWeight="SemiBold" Margin="0,0,0,5"/><DatePicker x:Name="EditorDate" AutomationProperties.Name="일정 날짜"/></StackPanel>
        <StackPanel x:Name="EditorTimeField" Grid.Column="1"><TextBlock Text="시간 · 선택" Foreground="#666872" Margin="0,0,0,5"/><TextBox x:Name="EditorTime" MaxLength="5" ToolTip="09:30 / 비워 두면 종일" AutomationProperties.Name="일정 시간"/></StackPanel>
      </Grid>
      <StackPanel x:Name="EditorExtras">
      <TextBlock Text="종류" FontWeight="SemiBold" Margin="0,11,0,5"/>
      <UniformGrid x:Name="EditorKinds" Rows="1" Columns="3">
        <RadioButton Content="일반 일정" Tag="event" GroupName="ScheduleKinds"/>
        <RadioButton Content="회의" Tag="meeting" GroupName="ScheduleKinds"/>
        <RadioButton Content="중요 알림" Tag="important" GroupName="ScheduleKinds"/>
      </UniformGrid>
      <TextBlock Text="메모" FontWeight="SemiBold" Margin="0,11,0,5"/>
      <TextBox x:Name="EditorNotes" Height="74" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" MaxLength="1000" AutomationProperties.Name="일정 메모"/>
      </StackPanel>
    </StackPanel>
    <StackPanel x:Name="EditorGoal" Margin="0,10,0,0">
      <TextBlock Text="진행률 (%)" Margin="0,0,0,4"/>
      <TextBox x:Name="EditorPercent" Width="80" HorizontalAlignment="Left" MaxLength="3" Padding="5" AutomationProperties.Name="목표 진행률"/>
    </StackPanel>
    </StackPanel>
    </Border>
    <TextBlock x:Name="EditorError" Foreground="#963B31" TextWrapping="Wrap"/>
    <DockPanel Margin="0,11,0,0">
      <Button x:Name="EditorGoogle" Visibility="Collapsed" DockPanel.Dock="Left" Content="Google에서 계속 ↗" Foreground="#305FA8" Background="#EDF4FF" Padding="9,5" ToolTip="제목·날짜·시간·메모를 Google 캘린더로 보내요. 브라우저에서 저장하면 등록돼요."/>
      <Button x:Name="EditorDelete" DockPanel.Dock="Left" Content="삭제" Padding="9,5"/>
      <Button x:Name="EditorSave" DockPanel.Dock="Right" Content="저장" Background="#E9EDFF" Foreground="#46589E" Padding="12,5" IsDefault="True"/>
      <Button DockPanel.Dock="Right" Content="취소" Padding="12,5" IsCancel="True" Margin="0,0,5,0"/>
      <Border/>
    </DockPanel>
  </StackPanel>
  </Border>
</Window>
'@

$scheduleView = [Windows.Markup.XamlReader]::Parse(@'
<DockPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="Transparent">
  <DockPanel.Resources>
    <Style x:Key="ScheduleDayButton" TargetType="Button">
      <Setter Property="Padding" Value="4,3"/><Setter Property="BorderThickness" Value="0,1,1,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="Cell" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Background="{TemplateBinding Background}" CornerRadius="2" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Top"/>
        </Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Cell" Property="Background" Value="#F1F3FD"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Cell" Property="BorderBrush" Value="#798BD0"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ScheduleEntryButton" TargetType="Button" BasedOn="{StaticResource ScheduleDayButton}">
      <Setter Property="MinHeight" Value="24"/><Setter Property="Margin" Value="0,2,0,0"/><Setter Property="Padding" Value="1,3"/><Setter Property="BorderThickness" Value="0"/>
    </Style>
    <Style x:Key="ScheduleChipButton" TargetType="Button" BasedOn="{StaticResource ScheduleEntryButton}">
      <Setter Property="MinHeight" Value="17"/><Setter Property="Margin" Value="0,0,0,1"/><Setter Property="Padding" Value="4,0"/><Setter Property="Background" Value="Transparent"/>
    </Style>
    <Style x:Key="SummaryGrip" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe UI Symbol"/><Setter Property="Text" Value="⠿"/>
      <Setter Property="Cursor" Value="SizeAll"/><Setter Property="ToolTip" Value="끌어서 카드 순서 변경"/>
      <Setter Property="Foreground" Value="#A7A8AD"/><Setter Property="FontSize" Value="15"/>
      <Setter Property="Padding" Value="0,0,8,0"/><Setter Property="Background" Value="Transparent"/>
    </Style>
    <Style x:Key="ScheduleCard" TargetType="Border"><Setter Property="Background" Value="White"/><Setter Property="BorderBrush" Value="#EFEFEB"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="7"/><Setter Property="Padding" Value="11"/></Style>
  </DockPanel.Resources>
  <TextBlock x:Name="ScheduleWarning" DockPanel.Dock="Top" Visibility="Collapsed" Foreground="#963B31" Text="일정 파일을 읽지 못했어. 원본은 그대로 있어." TextWrapping="Wrap" Margin="3,0,3,7"/>
  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <Grid x:Name="ScheduleLayout">
      <Grid.ColumnDefinitions><ColumnDefinition x:Name="AsideColumn" Width="*"/><ColumnDefinition x:Name="CalendarColumn" Width="0"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition x:Name="MainRow" Height="460"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <Border x:Name="ScheduleAside" Style="{StaticResource ScheduleCard}" Padding="12">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="3,0,2,12" Height="31">
            <Button DockPanel.Dock="Right" x:Name="UnplannedOnly" Background="#F0F2FC" Foreground="#535F9F" Content="날짜 미지정" FontSize="12" Padding="10,4" ToolTip="날짜 없는 할 일만 보기"/>
            <TextBlock Text="할 일" Foreground="#292A32" FontWeight="Bold" FontSize="19" VerticalAlignment="Center"/>
          </DockPanel>
          <Border DockPanel.Dock="Top" x:Name="PomodoroHost" Margin="0,0,0,9"/>
          <Border x:Name="PlannerTaskHost"/>
        </DockPanel>
      </Border>
      <Border x:Name="CalendarCard" Style="{StaticResource ScheduleCard}">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="1,0,1,10">
            <Button x:Name="ScheduleAdd" DockPanel.Dock="Right" Content="＋ 일정" MinHeight="31" FontWeight="SemiBold" Background="#E9EDFF" Foreground="#46589E" Padding="9,4"/>
            <Button x:Name="ScheduleToday" DockPanel.Dock="Left" Content="오늘" Padding="6,4"/>
            <Button x:Name="SchedulePrevious" DockPanel.Dock="Left" Content="‹" FontSize="18" Padding="7,0" Margin="4,0,0,0" AutomationProperties.Name="이전 달"/>
            <Button x:Name="ScheduleNext" DockPanel.Dock="Left" Content="›" FontSize="18" Padding="7,0" Margin="2,0,0,0" AutomationProperties.Name="다음 달"/>
            <TextBlock x:Name="ScheduleMonth" FontSize="19" FontWeight="Bold" Foreground="#303138" Margin="10,0,4,0" VerticalAlignment="Center"/>
          </DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="3,0,2,7" Height="25">
            <CheckBox x:Name="GoogleSwitch" DockPanel.Dock="Left" VerticalAlignment="Center" Cursor="Hand" FontSize="12" Foreground="#305FA8" Content="Google 캘린더" ToolTip="Codex에 연결된 기본 캘린더와 공휴일을 표시해요. 체크를 끄면 이 위젯에서 조회를 중단해요."/>
            <Button x:Name="GoogleRefresh" DockPanel.Dock="Right" AutomationProperties.Name="Google 캘린더 새로고침" ToolTip="Google 캘린더 새로고침" Padding="7,4" Background="#EDF4FF">
              <Path Data="M12,5 A5.5,5.5 0 1 0 12,9 M12,1 L12,5 L8,5" Stroke="#3866A8" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
            </Button>
            <TextBlock x:Name="GoogleStatus" Margin="9,0" VerticalAlignment="Center" Foreground="#676C78" FontSize="11" FontWeight="Normal" TextTrimming="CharacterEllipsis"/>
          </DockPanel>
          <Border DockPanel.Dock="Top" Background="#FAFAF8" CornerRadius="6" Padding="0,4" Margin="0,0,0,4">
          <UniformGrid Columns="7" TextBlock.TextAlignment="Center" TextBlock.Foreground="#666872" TextBlock.FontSize="11">
            <TextBlock Text="일" Foreground="#AF6459"/><TextBlock Text="월"/><TextBlock Text="화"/><TextBlock Text="수"/><TextBlock Text="목"/><TextBlock Text="금"/><TextBlock Text="토"/>
          </UniformGrid>
          </Border>
          <Border BorderThickness="1,0,0,1" BorderBrush="#EFEFEB"><UniformGrid x:Name="ScheduleCells" Columns="7"/></Border>
        </DockPanel>
      </Border>
      <UniformGrid x:Name="SummaryStrip" Grid.Row="2" Grid.ColumnSpan="2" Margin="-4,12,-4,0" Columns="4">
        <Border x:Name="DayCard" Style="{StaticResource ScheduleCard}" Margin="4,0" Padding="12,10">
          <DockPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,5">
              <TextBlock x:Name="DayCardGrip" Style="{StaticResource SummaryGrip}"/>
              
              <TextBlock x:Name="ScheduleDate" FontSize="13" FontWeight="Bold" Foreground="#303138" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel x:Name="ScheduleDayEntries"/></ScrollViewer>
          </DockPanel>
        </Border>
        <Border x:Name="AlertCard" Style="{StaticResource ScheduleCard}" Margin="4,0" Padding="12,10">
          <DockPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,5">
              <TextBlock x:Name="AlertCardGrip" Style="{StaticResource SummaryGrip}"/>
              
              <TextBlock Text="중요 알림" FontSize="13" FontWeight="Bold" Foreground="#303138" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel x:Name="ScheduleImportant"/></ScrollViewer>
          </DockPanel>
        </Border>
        <Border x:Name="MeetingCard" Style="{StaticResource ScheduleCard}" Margin="4,0" Padding="12,10">
          <DockPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,5">
              <TextBlock x:Name="MeetingCardGrip" Style="{StaticResource SummaryGrip}"/>
              
              <TextBlock Text="다가오는 회의" FontSize="13" FontWeight="Bold" Foreground="#303138" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel x:Name="ScheduleMeetings"/></ScrollViewer>
          </DockPanel>
        </Border>
        <Border x:Name="GoalCard" Style="{StaticResource ScheduleCard}" Margin="4,0" Padding="12,10">
          <DockPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,5">
              <TextBlock x:Name="GoalCardGrip" Style="{StaticResource SummaryGrip}"/>
              <Button x:Name="GoalEdit" Background="#E9EDFF" Foreground="#46589E" DockPanel.Dock="Right" Content="설정" Padding="7,2" FontSize="11"/>
              <TextBlock Text="현재 목표" FontSize="13" FontWeight="Bold" Foreground="#303138" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            </DockPanel>
            <StackPanel>
              <DockPanel><TextBlock x:Name="GoalPercent" DockPanel.Dock="Right" FontSize="18" Foreground="#526498" FontWeight="Bold"/><TextBlock x:Name="GoalName" Foreground="#666872" VerticalAlignment="Center" FontSize="12" TextTrimming="CharacterEllipsis"/></DockPanel>
              <ProgressBar x:Name="GoalProgress" Minimum="0" Maximum="100" Height="5" Margin="0,7,0,0" Foreground="#B3BFEA" Background="#F4F4F2" BorderThickness="0">
                <ProgressBar.Template><ControlTemplate TargetType="ProgressBar"><Grid><Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="3"/><Border x:Name="PART_Indicator" HorizontalAlignment="Left" Background="{TemplateBinding Foreground}" CornerRadius="3"/></Grid></ControlTemplate></ProgressBar.Template>
              </ProgressBar>
            </StackPanel>
          </DockPanel>
        </Border>
      </UniformGrid>
    </Grid>
  </ScrollViewer>
</DockPanel>
'@)
$scheduleBrush = [Windows.Media.BrushConverter]::new()
$taskWorkspace = $scheduleTab.Content
$scheduleTab.Content = $scheduleView
# The planner has its own XAML namescope. Keep the task visibility triggers resolvable.
$scheduleView.RegisterName('TaskStatus', $taskStatus)
$scheduleView.RegisterName('ReminderToggle', $taskReminderToggle)
$scheduleView.FindName('PlannerTaskHost').Child = $taskWorkspace
Read-Schedule
if (-not $script:scheduleWritable) { $scheduleView.FindName('ScheduleWarning').Visibility = 'Visible' }
$scheduleView.FindName('ScheduleToday').Add_Click({ Set-ScheduleDay ([DateTime]::Today) })
$scheduleView.FindName('SchedulePrevious').Add_Click({ Set-ScheduleDay ($script:scheduleMonth.AddMonths(-1)) })
$scheduleView.FindName('ScheduleNext').Add_Click({ Set-ScheduleDay ($script:scheduleMonth.AddMonths(1)) })
$scheduleView.FindName('ScheduleAdd').Add_Click({ Show-ScheduleEditor })
$scheduleView.FindName('GoalEdit').Add_Click({ Show-ScheduleEditor -Goal })
$scheduleView.Add_SizeChanged({ param($control, $event) Set-ScheduleLayout $event.NewSize.Width })
Initialize-SummaryStrip
$scheduleView.FindName('UnplannedOnly').Add_Click({
    param($button,$event)
    $script:onlyUnplanned = -not $script:onlyUnplanned
    $button.Content = if ($script:onlyUnplanned) { '전체 보기' } else { '날짜 미지정' }
    $button.ToolTip = if ($script:onlyUnplanned) { '날짜 필터 해제' } else { '날짜 없는 할 일만 보기' }
    $taskScroll.ScrollToTop()
    Render-Tasks
})
$tabs.Add_SelectionChanged({
    param($control, $event)
    if ($event.Source -ne $tabs) { return }
    Set-ChatPlacement
    if ($tabs.SelectedItem -eq $scheduleTab) {
        Set-ScheduleLayout ($chat.Width - 36)
        Render-Tasks
    }
})
Set-ScheduleLayout ($chat.Width - 36)

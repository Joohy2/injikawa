$script:taskFile = Join-Path $PSScriptRoot 'Tasks.json'
$script:tasks = @()
$script:taskFileReadable = $true
$taskPanel = $chat.FindName('TaskItems')
$taskTitle = $chat.FindName('TaskTitle')
$taskDate = $chat.FindName('TaskDate')
$taskTime = $chat.FindName('TaskTime')
$taskStatus = $chat.FindName('TaskStatus')
$taskReminderToggle = $chat.FindName('ReminderToggle')
$taskEmpty = $chat.FindName('TaskEmpty')
$taskEmptyText = $chat.FindName('TaskEmptyText')
$taskCounts = $chat.FindName('TaskCounts')
$importantOnly = $chat.FindName('ImportantOnly')
$taskScroll = $chat.FindName('TaskScroll')
$taskSave = $chat.FindName('AddTask')
$taskCancelEdit = $chat.FindName('CancelReminderEdit')
$script:editingTaskId = $null
$script:taskDragStart = $null
$script:taskDragIndicator = $null
$script:taskDragScrollAfter = [DateTime]::MinValue
$taskDragFormat = 'Injikawa.TaskId'

function Save-Tasks([object[]]$Next) {
    if (-not $script:taskFileReadable) { throw '기존 할 일 파일을 읽지 못했어.' }
    $tmp = $script:taskFile + '.tmp'
    try {
        $json = ConvertTo-Json -InputObject @($Next) -Depth 4
        [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($script:taskFile)) {
            [IO.File]::Replace($tmp, $script:taskFile, [NullString]::Value)
        } else {
            [IO.File]::Move($tmp, $script:taskFile)
        }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
    $script:tasks = @($Next)
}

function Read-Tasks {
    if (-not [IO.File]::Exists($script:taskFile)) { return }
    try {
        $json = [IO.File]::ReadAllText($script:taskFile)
        if (-not $json.TrimStart().StartsWith('[')) { throw 'Expected task array.' }
        $parsed = ConvertFrom-Json -InputObject $json
        $script:tasks = @($parsed | Where-Object { $null -ne $_ })
        foreach ($item in $script:tasks) {
            if (-not $item.id -or -not $item.title) { throw 'Invalid task.' }
            if ($item.dueUtc) { [void][DateTimeOffset]::Parse([string]$item.dueUtc) }
        }
    } catch {
        $script:tasks = @()
        $script:taskFileReadable = $false
        $taskStatus.Text = '할 일 파일을 읽지 못했어. 파일을 보존했어.'
    }
}

function Reset-TaskFields {
    $script:editingTaskId = $null
    $taskSave.Content = '추가'
    $taskCancelEdit.Visibility = 'Collapsed'
    $taskTitle.IsReadOnly = $false
    $taskTitle.Clear()
    $taskDate.SelectedDate = $null
    $taskTime.Clear()
    $taskReminderToggle.IsChecked = $false
    if ($taskTitle.IsVisible) { [void]$taskTitle.Focus() }
}

function Edit-Task([string]$Id, [switch]$ReminderOnly) {
    $item = $script:tasks | Where-Object id -eq $Id | Select-Object -First 1
    if (-not $item) { return }
    $script:editingTaskId = $Id
    $taskTitle.Text = $item.title
    $taskTitle.IsReadOnly = $ReminderOnly.IsPresent
    $taskSave.Content = '저장'
    $taskCancelEdit.Visibility = 'Visible'
    $taskReminderToggle.IsChecked = $ReminderOnly.IsPresent -or [bool]$item.dueUtc
    $taskDate.SelectedDate = $null
    $taskTime.Clear()
    if ($item.dueUtc) {
        $localDue = [DateTimeOffset]::Parse([string]$item.dueUtc).ToLocalTime()
        $taskDate.SelectedDate = $localDue.Date
        $taskTime.Text = $localDue.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    }
    $taskStatus.Text = ''
    if ($ReminderOnly) {
        [void]$taskDate.Focus()
    } else {
        [void]$taskTitle.Focus()
        $taskTitle.SelectAll()
    }
}

function Get-TaskReminderFromFields([string]$PreviousDue) {
    if (-not $taskReminderToggle.IsChecked) { return $null }
    $parsed = [DateTime]::MinValue
    if (-not $taskDate.SelectedDate -or -not [DateTime]::TryParseExact($taskTime.Text.Trim(), 'HH:mm', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)) {
        throw '알림을 받으려면 날짜와 시간(예: 09:30)을 넣어 줘.'
    }
    $localDate = $taskDate.SelectedDate.Date
    if ($PreviousDue) {
        $previous = [DateTimeOffset]::Parse($PreviousDue).ToLocalTime()
        if ($previous.Date -eq $localDate -and $previous.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture) -eq $taskTime.Text.Trim()) {
            return $PreviousDue
        }
    }
    $due = [DateTimeOffset]::new($localDate.Add($parsed.TimeOfDay))
    if ($due -le [DateTimeOffset]::Now) { throw '알림 시간은 지금보다 뒤로 골라 줘.' }
    return $due.ToUniversalTime().ToString('o')
}

function Save-TaskFromFields {
    $title = $taskTitle.Text.Trim()
    if (-not $title) { $taskStatus.Text = '할 일을 먼저 적어 줘.'; return }
    if ($title.Length -gt 200) { $taskStatus.Text = '할 일은 200자 이내로 적어 줘.'; return }
    $editing = if ($script:editingTaskId) { $script:tasks | Where-Object id -eq $script:editingTaskId | Select-Object -First 1 }
    if ($script:editingTaskId -and -not $editing) {
        Reset-TaskFields
        $taskStatus.Text = '수정할 할 일을 찾지 못했어.'
        return
    }
    try { $due = Get-TaskReminderFromFields $editing.dueUtc } catch { $taskStatus.Text = $_.Exception.Message; return }
    try {
        if ($editing) {
            $next = @(
                foreach ($item in $script:tasks) {
                    if ($item.id -eq $editing.id) {
                        $updated = $item.PSObject.Copy()
                        $updated.title = $title
                        $updated.dueUtc = $due
                        if ($due -ne $item.dueUtc) { $updated.notified = $false }
                        $updated
                    } else {
                        $item
                    }
                }
            )
            Save-Tasks $next
            Render-Tasks
        } else {
            Add-SavedTask $title $due
        }
    } catch { $taskStatus.Text = '할 일을 저장하지 못했어.'; return }
    $taskStatus.Text = ''
    Reset-TaskFields
}

function Add-SavedTask([string]$Title, [string]$DueUtc) {
    $title = $Title.Trim()
    if ($title.Length -lt 1 -or $title.Length -gt 200) { throw '할 일은 1~200자로 적어 줘.' }
    $item = [pscustomobject]@{ id = [guid]::NewGuid().ToString('n'); title = $title; dueUtc = $DueUtc; done = $false; notified = $false }
    Save-Tasks (@($script:tasks) + @($item))
    Render-Tasks
}

function Set-TaskDone([string]$Id, [bool]$Done) {
    $next = @(
        foreach ($item in $script:tasks) {
            $updated = $item.PSObject.Copy()
            if ($updated.id -eq $Id) { $updated.done = $Done }
            $updated
        }
    )
    try {
        Save-Tasks $next
        $taskStatus.Text = ''
    } catch { $taskStatus.Text = '완료 상태를 저장하지 못했어.' }
    Render-Tasks
}

function Move-TaskTo([string]$Id, [string]$TargetId, [bool]$After) {
    if ($Id -eq $TargetId) { return }
    $item = $script:tasks | Where-Object id -eq $Id | Select-Object -First 1
    $target = $script:tasks | Where-Object id -eq $TargetId | Select-Object -First 1
    if (-not $item -or -not $target -or [bool]$item.done -ne [bool]$target.done) { return }
    $next = [Collections.Generic.List[object]]::new()
    foreach ($entry in $script:tasks) {
        if ($entry.id -eq $Id) { continue }
        if ($entry.id -eq $TargetId -and -not $After) { $next.Add($item) }
        $next.Add($entry)
        if ($entry.id -eq $TargetId -and $After) { $next.Add($item) }
    }
    try { Save-Tasks ($next.ToArray()); $taskStatus.Text = '' }
    catch { $taskStatus.Text = '할 일 순서를 저장하지 못했어.' }
    Render-Tasks
}

function Clear-TaskDropIndicator {
    if ($script:taskDragIndicator) {
        $script:taskDragIndicator.Card.BorderThickness = $script:taskDragIndicator.Thickness
        $script:taskDragIndicator.Card.BorderBrush = $script:taskDragIndicator.Brush
        $script:taskDragIndicator = $null
    }
}

function Enable-TaskDrag($Card) {
    $Card.AllowDrop = $true
    $Card.Add_PreviewMouseLeftButtonDown({
        param($control, $event)
        $script:taskDragStart = $null
        for ($source = $event.OriginalSource; $source -and $source -ne $control;) {
            if ($source -is [Windows.Controls.Primitives.ButtonBase] -and $source.Uid -ne 'TaskDetails') { return }
            if ($source -is [Windows.FrameworkContentElement]) { $source = $source.Parent }
            elseif ($source -is [Windows.Media.Visual]) { $source = [Windows.Media.VisualTreeHelper]::GetParent($source) }
            else { break }
        }
        $script:taskDragStart = @{ Id = $control.Tag; Point = $event.GetPosition($control) }
    })
    $Card.Add_PreviewMouseLeftButtonUp({ $script:taskDragStart = $null })
    $Card.Add_PreviewMouseMove({
        param($control, $event)
        if ($event.LeftButton -ne [Windows.Input.MouseButtonState]::Pressed) { $script:taskDragStart = $null; return }
        if (-not $script:taskDragStart -or $script:taskDragStart.Id -ne $control.Tag) { return }
        $point = $event.GetPosition($control)
        $start = $script:taskDragStart.Point
        if ([Math]::Abs($point.X - $start.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and
            [Math]::Abs($point.Y - $start.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
        $script:taskDragStart = $null
        if ([Windows.Input.Mouse]::Captured -is [Windows.Controls.Button] -and [Windows.Input.Mouse]::Captured.Uid -eq 'TaskDetails') {
            [Windows.Input.Mouse]::Captured.ReleaseMouseCapture()
        }
        $data = [Windows.DataObject]::new($taskDragFormat, [string]$control.Tag)
        $event.Handled = $true
        try { [void][Windows.DragDrop]::DoDragDrop($control, $data, [Windows.DragDropEffects]::Move) }
        finally { Clear-TaskDropIndicator }
    })
    $Card.Add_DragOver({
        param($control, $event)
        $event.Effects = [Windows.DragDropEffects]::None
        $event.Handled = $true
        if (-not $event.Data.GetDataPresent($taskDragFormat)) { return }
        $from = $script:tasks | Where-Object id -eq $event.Data.GetData($taskDragFormat) | Select-Object -First 1
        $to = $script:tasks | Where-Object id -eq $control.Tag | Select-Object -First 1
        if (-not $from -or -not $to -or [bool]$from.done -ne [bool]$to.done) { Clear-TaskDropIndicator; return }
        $event.Effects = [Windows.DragDropEffects]::Move
        if (-not $script:taskDragIndicator -or $script:taskDragIndicator.Card -ne $control) {
            Clear-TaskDropIndicator
            $script:taskDragIndicator = @{ Card = $control; Brush = $control.BorderBrush; Thickness = $control.BorderThickness }
            $control.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#93A2DC')
        }
        $control.BorderThickness = if ($event.GetPosition($control).Y -ge $control.ActualHeight / 2) {
            [Windows.Thickness]::new(0, 0, 0, 2)
        } else { [Windows.Thickness]::new(0, 2, 0, 0) }
        $now = [DateTime]::UtcNow
        if ($now -ge $script:taskDragScrollAfter) {
            $y = $event.GetPosition($taskScroll).Y
            if ($y -lt 22) { $taskScroll.LineUp() }
            elseif ($y -gt $taskScroll.ActualHeight - 22) { $taskScroll.LineDown() }
            $script:taskDragScrollAfter = $now.AddMilliseconds(80)
        }
    })
    $Card.Add_DragLeave({
        param($control, $event)
        if ($script:taskDragIndicator -and $script:taskDragIndicator.Card -eq $control) { Clear-TaskDropIndicator }
    })
    $Card.Add_Drop({
        param($control, $event)
        $event.Handled = $true
        if (-not $event.Data.GetDataPresent($taskDragFormat)) { return }
        $after = $event.GetPosition($control).Y -ge $control.ActualHeight / 2
        Clear-TaskDropIndicator
        Move-TaskTo ([string]$event.Data.GetData($taskDragFormat)) $control.Tag $after
    })
}

function Set-TaskImportance([string]$Id, [bool]$Important) {
    $next = @(
        foreach ($item in $script:tasks) {
            if ($item.id -eq $Id) {
                $item = $item.PSObject.Copy()
                $item | Add-Member -NotePropertyName important -NotePropertyValue $Important -Force
            }
            $item
        }
    )
    try { Save-Tasks $next; $taskStatus.Text = '' }
    catch { $taskStatus.Text = '중요 표시를 저장하지 못했어.' }
    Render-Tasks
}

function New-TaskMenu($Item) {
    $menu = [Windows.Controls.ContextMenu]::new()
    $menu.Placement = [Windows.Controls.Primitives.PlacementMode]::Bottom
    $important = [Windows.Controls.MenuItem]::new()
    $important.Header = '중요 표시'
    $important.Tag = $Item.id
    $important.IsCheckable = $true
    $important.IsChecked = [bool]$Item.important
    $important.Add_Click({ param($entry, $event) Set-TaskImportance $entry.Tag ([bool]$entry.IsChecked) })
    [void]$menu.Items.Add($important)
    $plan = [Windows.Controls.MenuItem]::new()
    $plan.Header = if ($Item.plannedDate) { '달력 날짜 변경' } else { '달력 날짜 지정' }
    $plan.Tag = $Item.id
    $plan.Add_Click({
        param($entry, $event)
        $selected = $script:tasks | Where-Object id -eq $entry.Tag | Select-Object -First 1
        if ($selected) { Show-ScheduleEditor -Task $selected }
    })
    [void]$menu.Items.Add($plan)
    [void]$menu.Items.Add([Windows.Controls.Separator]::new())
    $remove = [Windows.Controls.MenuItem]::new()
    $remove.Header = '삭제'
    $remove.Tag = $Item.id
    $remove.Add_Click({
        param($entry, $event)
        try {
            Save-Tasks @($script:tasks | Where-Object id -ne $entry.Tag)
            if ($script:editingTaskId -eq $entry.Tag) { Reset-TaskFields }
            $taskStatus.Text = ''
        }
        catch { $taskStatus.Text = '할 일을 삭제하지 못했어.' }
        Render-Tasks
    })
    [void]$menu.Items.Add($remove)
    return $menu
}

function Get-TaskDisplayTitle([string]$Title) {
    # Imported lists can include a manual number. Preserve the saved title for editing.
    $Title -replace '^\s*\d{1,3}[.)](?!\d)\s*(?=\S)', ''
}

function Render-Tasks {
    if ($scheduleView -and $tabs.SelectedItem -eq $scheduleTab) { Render-Schedule }
    $offset = $taskScroll.VerticalOffset
    $taskPanel.Children.Clear()
    $visible = if ($importantOnly.IsChecked) { $script:tasks | Where-Object important } else { $script:tasks }
    $undated = $script:onlyUnplanned -and $tabs.SelectedItem -eq $scheduleTab
    if ($undated) { $visible = $visible | Where-Object { -not $_.plannedDate -and -not $_.dueUtc -and -not $_.done } }
    $items = @($visible | Where-Object { $_ -and -not $_.done }) + @($visible | Where-Object done)
    $taskEmpty.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $taskScroll.Visibility = if ($items.Count) { 'Visible' } else { 'Collapsed' }
    $taskEmptyText.Text = if ($undated) { '날짜 미지정 항목이 없어' } elseif ($importantOnly.IsChecked) { '중요 표시한 할 일이 없어' } else { '아직 할 일이 없어' }
    $done = @($items | Where-Object done).Count
    $taskCounts.Text = if ($importantOnly.IsChecked) { "중요 $($items.Count)개" } else { ('남은 {0}개 · 완료 {1}개' -f ($items.Count - $done), $done) }
    if (-not $items.Count) { return }
    $color = [Windows.Media.BrushConverter]::new()
    $borderBrush = $color.ConvertFromString('#F0F0EF')
    $completedBackground = $color.ConvertFromString('#F4F4F2')
    $muted = $color.ConvertFromString('#666872')
    $textColor = $color.ConvertFromString('#303138')
    $inactiveBackground = [Windows.Media.Brushes]::Transparent
    $importantColor = $color.ConvertFromString('#AA5743')
    $ordinal = 0
    foreach ($item in $items) {
        $ordinal++
        $card = [Windows.Controls.Border]::new()
        $card.Padding = [Windows.Thickness]::new(3, 9, 3, 9)
        $card.BorderThickness = [Windows.Thickness]::new(0, 0, 0, 1)
        $card.BorderBrush = $borderBrush
        $card.Background = if ($item.done) { $completedBackground } else { [Windows.Media.Brushes]::White }
        $card.Add_MouseEnter({ param($c,$e) $c.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#F7F8FD') })
        $card.Add_MouseLeave({ param($c,$e) $c.Background = if ($c.Uid -eq 'Done') { [Windows.Media.BrushConverter]::new().ConvertFromString('#F4F4F2') } else { [Windows.Media.Brushes]::White } })
        $card.Uid = if ($item.done) { 'Done' } else { 'Open' }
        $card.Tag = $item.id
        Enable-TaskDrag $card
        $row = [Windows.Controls.DockPanel]::new()
        $handle = [Windows.Controls.TextBlock]::new()
        $handle.Text = '⠿'
        $handle.Background = [Windows.Media.Brushes]::Transparent
        $handle.Padding = [Windows.Thickness]::new(2,0,3,0)
        $handle.FontFamily = [Windows.Media.FontFamily]::new('Segoe UI Symbol')
        $handle.FontSize = 15
        $handle.Cursor = [Windows.Input.Cursors]::SizeNS
        $handle.Foreground = $color.ConvertFromString('#A7A8AD')
        $handle.Margin = [Windows.Thickness]::new(0, 0, 4, 0)
        $handle.ToolTip = '끌어서 순서 변경 · 달력에 놓으면 날짜 지정'
        [Windows.Controls.DockPanel]::SetDock($handle, 'Left')
        [void]$row.Children.Add($handle)
        $check = [Windows.Controls.CheckBox]::new()
        $check.Style = $chat.Resources['TaskCheck']
        $check.Tag = $item.id
        $check.IsChecked = [bool]$item.done
        $check.VerticalAlignment = 'Top'
        $check.Margin = [Windows.Thickness]::new(0, 2, 8, 0)
        [Windows.Automation.AutomationProperties]::SetName($check, "완료: $($item.title)")
        $check.Add_Click({ param($control, $event) Set-TaskDone $control.Tag ([bool]$control.IsChecked) })
        [Windows.Controls.DockPanel]::SetDock($check, 'Left')
        [void]$row.Children.Add($check)
        $more = [Windows.Controls.Button]::new()
        $more.Content = '⋯'
        $more.Padding = [Windows.Thickness]::new(3, 2, 3, 2)
        $more.MinWidth = 20
        $more.Margin = [Windows.Thickness]::new(5, 0, 0, 0)
        $more.FontSize = 14
        $more.Foreground = $color.ConvertFromString('#858792')
        $more.Background = $inactiveBackground
        $more.VerticalAlignment = 'Top'
        $more.ToolTip = '중요 표시, 달력 날짜, 삭제'
        [Windows.Automation.AutomationProperties]::SetName($more, "할 일 메뉴: $($item.title)")
        $more.ContextMenu = New-TaskMenu $item
        $more.Add_Click({
            param($control, $event)
            $control.ContextMenu.PlacementTarget = $control
            $control.ContextMenu.IsOpen = $true
        })
        [Windows.Controls.DockPanel]::SetDock($more, 'Right')
        [void]$row.Children.Add($more)
        $edit = [Windows.Controls.Button]::new()
        $edit.Tag = $item.id
        $edit.Content = [char]0xE70F
        $edit.FontFamily = [Windows.Media.FontFamily]::new('Segoe MDL2 Assets')
        $edit.ToolTip = '수정'
        $edit.Padding = $more.Padding
        $edit.Margin = $more.Margin
        $edit.FontSize = 13
        $edit.Foreground = $more.Foreground
        $edit.Background = $inactiveBackground
        $edit.VerticalAlignment = 'Top'
        [Windows.Automation.AutomationProperties]::SetName($edit, "할 일 수정: $($item.title)")
        $edit.Add_Click({ param($control, $event) Edit-Task $control.Tag })
        [Windows.Controls.DockPanel]::SetDock($edit, 'Right')
        [void]$row.Children.Add($edit)
        $alarm = [Windows.Controls.Button]::new()
        $alarm.Tag = $item.id
        $alarm.Content = [char]0xEA8F
        $alarm.FontFamily = [Windows.Media.FontFamily]::new('Segoe MDL2 Assets')
        $alarm.Padding = $edit.Padding
        $alarm.Margin = $edit.Margin
        $alarm.FontSize = $edit.FontSize
        $alarm.Foreground = if ($item.dueUtc) { $color.ConvertFromString('#657AC8') } else { $more.Foreground }
        $alarm.Background = $inactiveBackground
        $alarm.VerticalAlignment = 'Top'
        $alarm.ToolTip = '이 할 일의 알림 설정'
        [Windows.Automation.AutomationProperties]::SetName($alarm, "알림 설정: $($item.title)")
        $alarm.Add_Click({ param($control, $event) Edit-Task $control.Tag -ReminderOnly })
        [Windows.Controls.DockPanel]::SetDock($alarm, 'Right')
        [void]$row.Children.Add($alarm)
        $content = [Windows.Controls.StackPanel]::new()
        $content.VerticalAlignment = 'Center'
        $label = [Windows.Controls.TextBlock]::new()
        $number = [Windows.Controls.TextBlock]::new()
        $number.Text = "$ordinal."
        $number.FontSize = 12
        $number.FontWeight = 'Normal'
        $number.Foreground = $muted
        $number.Margin = [Windows.Thickness]::new(0, 2, 6, 0)
        [Windows.Controls.DockPanel]::SetDock($number, 'Left')
        [void]$row.Children.Add($number)
        $label.Text = Get-TaskDisplayTitle $item.title
        $label.TextWrapping = 'Wrap'
        $label.FontWeight = 'Normal'
        $label.Foreground = if ($item.done) { $muted } else { $textColor }
        if ($item.done) { $label.TextDecorations = [Windows.TextDecorations]::Strikethrough }
        $details = [Windows.Controls.Button]::new()
        $details.Uid = 'TaskDetails'
        $details.Tag = $item.id
        $details.Content = $label
        $details.Padding = [Windows.Thickness]::new(0)
        $details.Background = [Windows.Media.Brushes]::Transparent
        $details.HorizontalAlignment = 'Left'
        $details.ToolTip = '클릭하면 상세 보기 · 끌어서 순서 변경'
        [Windows.Automation.AutomationProperties]::SetName($details, "할 일 상세: $($item.title)")
        $details.Add_Click({ param($button, $event) Open-TaskDetails $button.Tag })
        [void]$content.Children.Add($details)
        $steps = @($item.steps | Where-Object { $_ -and $_.title })
        if ($steps.Count -or $item.notes) {
            $summary = [Windows.Controls.TextBlock]::new()
            $finished = @($steps | Where-Object done).Count
            $summary.Text = if ($steps.Count) { "단계 $finished/$($steps.Count) 완료" } else { '메모 있음' }
            $summary.Foreground = $muted
            $summary.FontSize = 11
            $summary.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
            [void]$content.Children.Add($summary)
        }
        if ($item.important) {
            $badge = [Windows.Controls.TextBlock]::new()
            $badge.Text = '● 중요'
            $badge.Foreground = $importantColor
            $badge.FontSize = 11
            $badge.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
            [void]$content.Children.Add($badge)
        }
        if ($item.plannedDate) {
            $plannedLabel = [Windows.Controls.TextBlock]::new()
            $plannedLabel.Text = '예정 ' + $item.plannedDate
            $plannedLabel.Foreground = $importantColor
            $plannedLabel.FontSize = 11
            $plannedLabel.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
            [void]$content.Children.Add($plannedLabel)
        }
        if ($item.dueUtc) {
            $due = [DateTimeOffset]::Parse([string]$item.dueUtc).ToLocalTime()
            $schedule = [Windows.Controls.TextBlock]::new()
            $schedule.Foreground = $muted
            $schedule.FontSize = 11
            $schedule.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
            $schedule.Text = '알림 ' + $due.ToString('M월 d일 HH:mm')
            $schedule.TextWrapping = 'Wrap'
            [void]$content.Children.Add($schedule)
        }
        [void]$row.Children.Add($content)
        $card.Child = $row
        [void]$taskPanel.Children.Add($card)
    }
    $taskScroll.ScrollToVerticalOffset($offset)
}

function Save-TaskDetails([string]$Id, [string]$Notes, [object[]]$Steps) {
    if ($Notes.Length -gt 10000 -or $Steps.Count -gt 50) { throw '메모는 10,000자, 작업 단계는 50개까지 저장할 수 있어.' }
    if (-not ($script:tasks | Where-Object id -eq $Id)) { throw '이 할 일을 찾을 수 없어.' }
    $stepsToSave = @(
        foreach ($step in $Steps) {
            $title = ([string]$step.title).Trim()
            if ($title.Length -gt 200) { throw '각 작업 단계는 200자 이내로 적어 줘.' }
            if ($title) { [pscustomobject]@{ title = $title; done = [bool]$step.done } }
        }
    )
    $next = @(
        foreach ($item in $script:tasks) {
            if ($item.id -eq $Id) {
                $item = $item.PSObject.Copy()
                $item | Add-Member -NotePropertyName notes -NotePropertyValue $Notes -Force
                $item | Add-Member -NotePropertyName steps -NotePropertyValue $stepsToSave -Force
            }
            $item
        }
    )
    Save-Tasks $next
    Render-Tasks
}

function Update-TaskStepRows($Panel) {
    $done = 0
    for ($i = 0; $i -lt $Panel.Children.Count; $i++) {
        $row = $Panel.Children[$i].Tag
        $row.Check.Content = ('{0}.' -f ($i + 1))
        $row.Up.IsEnabled = $i -gt 0
        $row.Down.IsEnabled = $i -lt ($Panel.Children.Count - 1)
        if ($row.Check.IsChecked) { $done++ }
    }
    if ($Panel.Tag) {
        $count = $Panel.Children.Count
        $Panel.Tag.Progress.Text = "$done/$count 완료"
        $Panel.Tag.Empty.Visibility = if ($count) { 'Collapsed' } else { 'Visible' }
    }
}

function Add-TaskStepRow($Panel, [string]$Title, [bool]$Done) {
    $row = [Windows.Controls.DockPanel]::new()
    $row.Margin = [Windows.Thickness]::new(0, 0, 0, 5)
    $check = [Windows.Controls.CheckBox]::new()
    $check.IsChecked = $Done
    $check.Tag = $Panel
    $check.Add_Click({ param($control, $event) Update-TaskStepRows $control.Tag })
    $check.MinWidth = 48
    $check.VerticalAlignment = 'Center'
    [void]$row.Children.Add($check)
    $field = [Windows.Controls.TextBox]::new()
    $field.Text = $Title
    $field.MaxLength = 200
    $field.Padding = [Windows.Thickness]::new(4)
    [Windows.Automation.AutomationProperties]::SetName($field, '작업 단계 내용')
    $row.Tag = @{ Check = $check; Field = $field }
    foreach ($action in @(@{ Name = 'Remove'; Icon = '×'; Tip = '단계 삭제'; Offset = 0 }, @{ Name = 'Down'; Icon = '↓'; Tip = '아래로 이동'; Offset = 1 }, @{ Name = 'Up'; Icon = '↑'; Tip = '위로 이동'; Offset = -1 })) {
        $button = [Windows.Controls.Button]::new()
        $button.Content = $action.Icon
        $button.ToolTip = $action.Tip
        $button.Width = 28
        $button.Margin = [Windows.Thickness]::new(4, 0, 0, 0)
        $button.Tag = @{ Row = $row; Panel = $Panel; Offset = $action.Offset }
        $row.Tag[$action.Name] = $button
        [Windows.Automation.AutomationProperties]::SetName($button, $action.Tip)
        [Windows.Controls.DockPanel]::SetDock($button, 'Right')
        $button.Add_Click({
            param($control, $event)
            $info = $control.Tag
            $index = $info.Panel.Children.IndexOf($info.Row)
            $target = $index + $info.Offset
            if ($index -lt 0 -or $target -lt 0 -or $target -ge $info.Panel.Children.Count) { return }
            $info.Panel.Children.RemoveAt($index)
            if ($info.Offset) { $info.Panel.Children.Insert($target, $info.Row) }
            Update-TaskStepRows $info.Panel
        })
        [void]$row.Children.Add($button)
    }
    [void]$row.Children.Add($field)
    [void]$Panel.Children.Add($row)
    Update-TaskStepRows $Panel
    return $field
}

function New-TaskDetailsWindow($Item) {
    $dialog = New-Window @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="할 일 상세" Width="520" MinHeight="340" SizeToContent="Height" WindowStartupLocation="CenterOwner" WindowStyle="None"
        ResizeMode="NoResize" AllowsTransparency="True" ShowInTaskbar="False" UseLayoutRounding="True"
        FontFamily="Segoe UI, Malgun Gothic" FontSize="13" Background="Transparent" Foreground="#303138">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Foreground" Value="#505C99"/>
            <Setter Property="Background" Value="#F4F4F2"/>
            <Setter Property="MinHeight" Value="29"/>
            <Setter Property="Padding" Value="9,4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="ButtonSurface" CornerRadius="8" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ButtonSurface" Property="Opacity" Value="0.8"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="ButtonSurface" Property="Opacity" Value="0.4"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="TextBox">
            <Setter Property="Foreground" Value="#303138"/>
            <Setter Property="Background" Value="#FAFAF8"/>
            <Setter Property="BorderBrush" Value="#E2E2DF"/>
            <Setter Property="BorderThickness" Value="1"/>
        </Style>
    </Window.Resources>
    <Border x:Name="Paper" BorderBrush="#E5E4DF" BorderThickness="1" CornerRadius="16">
        <Grid Margin="18,14,18,15">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
            <DockPanel Margin="0,0,0,12">
                <Button x:Name="DetailClose" DockPanel.Dock="Right" Content="×" Width="29" Padding="0" FontSize="17" VerticalAlignment="Top" AutomationProperties.Name="상세 창 닫기"/>
                <StackPanel x:Name="DetailHeader" Margin="0,0,10,0" Background="Transparent">
                    <TextBlock Text="할 일 상세" Foreground="#666872" FontSize="12" FontWeight="SemiBold"/>
                    <TextBlock x:Name="DetailTitle" FontSize="21" FontWeight="SemiBold" TextWrapping="Wrap" MaxHeight="58" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
                </StackPanel>
            </DockPanel>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel>
                    <Border Background="White" BorderBrush="#EFEFEB" BorderThickness="1" CornerRadius="7" Padding="11" Margin="0,0,0,9">
                        <StackPanel>
                            <TextBlock Text="메모" FontWeight="SemiBold" Margin="0,0,0,6"/>
                            <Grid>
                                <TextBox x:Name="DetailNotes" MinHeight="84" MaxHeight="155" MaxLength="10000" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="8,6" AutomationProperties.Name="할 일 메모"/>
                                <TextBlock Text="기억할 내용이나 참고 링크를 적어 둬." Margin="10,8" Foreground="#73747B" IsHitTestVisible="False">
                                    <TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=DetailNotes}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers></Style></TextBlock.Style>
                                </TextBlock>
                            </Grid>
                        </StackPanel>
                    </Border>
                    <Border Background="White" BorderBrush="#EFEFEB" BorderThickness="1" CornerRadius="7" Padding="11">
                        <StackPanel>
                            <DockPanel Margin="0,0,0,8">
                                <Button x:Name="DetailAddStep" DockPanel.Dock="Right" Content="+ 단계 추가"/>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="작업 단계" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                    <Border Background="#F1F3FD" CornerRadius="6" Padding="7,2" Margin="8,0,0,0">
                                        <TextBlock x:Name="DetailProgress" Foreground="#505C99" FontSize="11"/>
                                    </Border>
                                </StackPanel>
                            </DockPanel>
                            <StackPanel x:Name="DetailSteps"/>
                            <Border x:Name="DetailEmptySteps" Background="#FAFAF8" CornerRadius="8" Padding="10,9">
                                <TextBlock Text="첫 단계를 추가하고, 끝낸 단계에 체크해 봐." Foreground="#666872" TextWrapping="Wrap"/>
                            </Border>
                        </StackPanel>
                    </Border>
                </StackPanel>
            </ScrollViewer>
            <DockPanel Grid.Row="2" Margin="0,12,0,0">
                <Button x:Name="DetailSave" DockPanel.Dock="Right" Content="저장" Background="#E9EDFF" Foreground="#46589E" FontWeight="SemiBold" Padding="17,5" Margin="6,0,0,0"/>
                <Button DockPanel.Dock="Right" Content="취소" Padding="15,5" IsCancel="True"/>
                <TextBlock x:Name="DetailStatus" Foreground="#AA5743" VerticalAlignment="Center" TextWrapping="Wrap"/>
            </DockPanel>
        </Grid>
    </Border>
</Window>
'@
    $area = [Windows.SystemParameters]::WorkArea
    $dialog.Width = [Math]::Min($dialog.Width, $area.Width)
    $dialog.MaxHeight = [Math]::Min(580, $area.Height)
    $dialog.MinHeight = [Math]::Min($dialog.MinHeight, $dialog.MaxHeight)
    $dialog.Tag = $Item.id
    $dialog.FindName('DetailTitle').Text = Get-TaskDisplayTitle $Item.title
    $dialog.FindName('DetailNotes').Text = [string]$Item.notes
    $panel = $dialog.FindName('DetailSteps')
    $panel.Tag = @{ Progress = $dialog.FindName('DetailProgress'); Empty = $dialog.FindName('DetailEmptySteps') }
    foreach ($step in $Item.steps) {
        if ($step -and $step.title) { [void](Add-TaskStepRow $panel $step.title ([bool]$step.done)) }
    }
    Update-TaskStepRows $panel
    $dialog.FindName('DetailClose').Add_Click({ param($control, $event) [Windows.Window]::GetWindow($control).Close() })
    $dialog.FindName('DetailHeader').Add_MouseLeftButtonDown({ param($control, $event) [Windows.Window]::GetWindow($control).DragMove() })
    $dialog.FindName('DetailAddStep').Add_Click({
        param($control, $event)
        $window = [Windows.Window]::GetWindow($control)
        $stepsPanel = $window.FindName('DetailSteps')
        if ($stepsPanel.Children.Count -ge 50) { $window.FindName('DetailStatus').Text = '작업 단계는 50개까지 넣을 수 있어.'; return }
        $field = Add-TaskStepRow $stepsPanel '' $false
        [void]$field.Focus()
        $field.BringIntoView()
    })
    $dialog.FindName('DetailSave').Add_Click({
        param($control, $event)
        $window = [Windows.Window]::GetWindow($control)
        $steps = @(
            foreach ($row in $window.FindName('DetailSteps').Children) {
                @{ title = $row.Tag.Field.Text; done = [bool]$row.Tag.Check.IsChecked }
            }
        )
        try {
            Save-TaskDetails $window.Tag $window.FindName('DetailNotes').Text $steps
            $window.DialogResult = $true
        } catch { $window.FindName('DetailStatus').Text = '상세 내용을 저장하지 못했어. ' + $_.Exception.Message }
    })
    return $dialog
}

function Open-TaskDetails([string]$Id) {
    $item = $script:tasks | Where-Object id -eq $Id | Select-Object -First 1
    if (-not $item) { return }
    $dialog = New-TaskDetailsWindow $item
    $dialog.Owner = $chat
    [void]$dialog.ShowDialog()
}

function Check-TaskReminders {
    $now = [DateTimeOffset]::UtcNow
    $due = @($script:tasks | Where-Object { $_.dueUtc -and -not $_.done -and -not $_.notified -and [DateTimeOffset]::Parse([string]$_.dueUtc) -le $now })
    if (-not $due.Count) { return }
    $ids = @($due | ForEach-Object id)
    $next = @(
        foreach ($item in $script:tasks) {
            $updated = $item.PSObject.Copy()
            if ($item.id -in $ids) { $updated.notified = $true }
            $updated
        }
    )
    try { Save-Tasks $next } catch { $taskStatus.Text = '알림 상태를 저장하지 못했어.'; return }
    $taskStatus.Text = '오, 할 일 시간 됐고~ ' + (($due | ForEach-Object title) -join ', ')
    $tabs.SelectedItem = $scheduleTab
    if (-not $chat.IsVisible) { Show-Chat $false }
    [Media.SystemSounds]::Asterisk.Play()
}

$taskSave.Add_Click({ Save-TaskFromFields })
$importantOnly.Add_Click({ $taskScroll.ScrollToTop(); Render-Tasks })
$taskCancelEdit.Add_Click({ Reset-TaskFields; $taskStatus.Text = '' })
$taskTitle.Add_KeyDown({ param($sender, $event) if ($event.Key -eq 'Enter') { $event.Handled = $true; Save-TaskFromFields } })
$taskTime.Add_KeyDown({ param($sender, $event) if ($event.Key -eq 'Enter') { $event.Handled = $true; Save-TaskFromFields } })
$taskDate.Add_DateValidationError({ param($sender, $event) $event.ThrowException = $false; $taskStatus.Text = '달력에서 날짜를 골라 줘.' })
$taskTimer = [Windows.Threading.DispatcherTimer]::new()
$taskTimer.Interval = [TimeSpan]::FromSeconds(15)
$taskTimer.Add_Tick({ Check-TaskReminders })
Read-Tasks
Render-Tasks

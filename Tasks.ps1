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
        $script:taskDragIndicator.Card.BorderThickness = [Windows.Thickness]::new(1)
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
            if ($source -is [Windows.Controls.Primitives.ButtonBase]) { return }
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
            $script:taskDragIndicator = @{ Card = $control; Brush = $control.BorderBrush }
            $control.BorderBrush = [Windows.Media.Brushes]::SeaGreen
        }
        $control.BorderThickness = if ($event.GetPosition($control).Y -ge $control.ActualHeight / 2) {
            [Windows.Thickness]::new(1, 0, 1, 2)
        } else { [Windows.Thickness]::new(1, 2, 1, 0) }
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

function Render-Tasks {
    $offset = $taskScroll.VerticalOffset
    $taskPanel.Children.Clear()
    $visible = if ($importantOnly.IsChecked) { $script:tasks | Where-Object important } else { $script:tasks }
    $items = @($visible | Where-Object { $_ -and -not $_.done }) + @($visible | Where-Object done)
    $taskEmpty.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $taskScroll.Visibility = if ($items.Count) { 'Visible' } else { 'Collapsed' }
    $taskEmptyText.Text = if ($importantOnly.IsChecked) { '중요 표시한 할 일이 없어' } else { '아직 할 일이 없어' }
    $done = @($items | Where-Object done).Count
    $taskCounts.Text = if ($importantOnly.IsChecked) { "중요 $($items.Count)개" } else { ('남은 {0}개 · 완료 {1}개' -f ($items.Count - $done), $done) }
    if (-not $items.Count) { return }
    $color = [Windows.Media.BrushConverter]::new()
    $borderBrush = $color.ConvertFromString('#DBE8E2')
    $completedBackground = $color.ConvertFromString('#EFF5F2')
    $muted = $color.ConvertFromString('#536F64')
    $textColor = $color.ConvertFromString('#293D36')
    $inactiveBackground = $color.ConvertFromString('#EEF4F1')
    $importantColor = $color.ConvertFromString('#925310')
    foreach ($item in $items) {
        $card = [Windows.Controls.Border]::new()
        $card.Margin = [Windows.Thickness]::new(0, 0, 0, 6)
        $card.Padding = [Windows.Thickness]::new(9, 7, 8, 7)
        $card.CornerRadius = [Windows.CornerRadius]::new(10)
        $card.BorderThickness = [Windows.Thickness]::new(1)
        $card.BorderBrush = $borderBrush
        $card.Background = if ($item.done) { $completedBackground } else { [Windows.Media.Brushes]::White }
        $card.Tag = $item.id
        Enable-TaskDrag $card
        $row = [Windows.Controls.DockPanel]::new()
        $handle = [Windows.Controls.TextBlock]::new()
        $handle.Text = '≡'
        $handle.Cursor = [Windows.Input.Cursors]::SizeNS
        $handle.Foreground = $muted
        $handle.Margin = [Windows.Thickness]::new(0, 0, 7, 0)
        $handle.ToolTip = '꾹 누르고 끌어서 순서 변경'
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
        $more.Padding = [Windows.Thickness]::new(7, 3, 7, 3)
        $more.Margin = [Windows.Thickness]::new(5, 0, 0, 0)
        $more.FontSize = 11
        $more.Background = $inactiveBackground
        $more.VerticalAlignment = 'Top'
        $more.ToolTip = '중요 표시, 삭제'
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
        $edit.Content = '수정'
        $edit.Padding = $more.Padding
        $edit.Margin = $more.Margin
        $edit.FontSize = $more.FontSize
        $edit.Foreground = $muted
        $edit.Background = $inactiveBackground
        $edit.VerticalAlignment = 'Top'
        [Windows.Automation.AutomationProperties]::SetName($edit, "할 일 수정: $($item.title)")
        $edit.Add_Click({ param($control, $event) Edit-Task $control.Tag })
        [Windows.Controls.DockPanel]::SetDock($edit, 'Right')
        [void]$row.Children.Add($edit)
        $alarm = [Windows.Controls.Button]::new()
        $alarm.Tag = $item.id
        $alarm.Content = '알림'
        $alarm.Padding = $edit.Padding
        $alarm.Margin = $edit.Margin
        $alarm.FontSize = $edit.FontSize
        $alarm.Foreground = $muted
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
        $label.Text = $item.title
        $label.TextWrapping = 'Wrap'
        $label.Foreground = if ($item.done) { $muted } else { $textColor }
        if ($item.done) { $label.TextDecorations = [Windows.TextDecorations]::Strikethrough } else { $label.FontWeight = 'SemiBold' }
        [void]$content.Children.Add($label)
        if ($item.important) {
            $badge = [Windows.Controls.TextBlock]::new()
            $badge.Text = '● 중요'
            $badge.Foreground = $importantColor
            $badge.FontSize = 11
            $badge.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
            [void]$content.Children.Add($badge)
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
    $tabs.SelectedIndex = 1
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

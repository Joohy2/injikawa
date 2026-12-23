# The planner and the pet share a single clock. Stopwatch keeps elapsed time
# independent of UI redraws and changes to the computer's wall clock.
$pomodoroView = [Windows.Markup.XamlReader]::Parse(@'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        CornerRadius="8" Background="#FFF6F2" Padding="9,7" TextBlock.FontSize="12">
  <StackPanel>
    <DockPanel LastChildFill="True">
      <Button x:Name="More" DockPanel.Dock="Right" Content="⋯" FontSize="16" Padding="3,0" Background="Transparent"
              ToolTip="뽀모도로 메뉴" AutomationProperties.Name="뽀모도로 메뉴" Width="23" Margin="3,0,0,0">
        <Button.ContextMenu>
          <ContextMenu Placement="Bottom">
            <MenuItem Header="현재 구간 다시 준비"/>
            <MenuItem Header="휴식 건너뛰기"/>
            <MenuItem Header="한 세트 초기화"/>
            <Separator/>
            <MenuItem Header="시간 설정"/>
          </ContextMenu>
        </Button.ContextMenu>
      </Button>
      <Button x:Name="Toggle" DockPanel.Dock="Right" Content="시작" Padding="5,3" FontSize="12" Width="64" Height="29" FontWeight="SemiBold"/>
      <Viewbox DockPanel.Dock="Left" Width="22" Height="22" Margin="0,0,7,0">
        <Canvas Width="24" Height="24">
          <Path Fill="#F08873" Data="M12,6 C-1,1 -2,21 10,22 Q12,22.4 14,22 C26,21 25,1 12,6 Z"/>
          <Path Fill="#B85E59" Data="M7,4 L11,5 Q10,1 15,1 Q12,3 13,5 L19,4 L15,7 L17,10 L12,8 L8,10 L9,7 Z"/>
          <Path Stroke="White" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M5,14 Q5,11 7,10"/>
        </Canvas>
      </Viewbox>
      <StackPanel DockPanel.Dock="Left" VerticalAlignment="Center">
        <TextBlock Text="뽀모도로" FontWeight="Bold" Foreground="#34343D" FontSize="12"/>
        <TextBlock x:Name="Phase" FontSize="11" Margin="0,1,0,0" Foreground="#6D6670"/>
      </StackPanel>
      <Viewbox MaxHeight="31" StretchDirection="DownOnly" Margin="5,0">
        <TextBlock x:Name="Time" FontSize="23" FontWeight="SemiBold" FontFamily="Segoe UI" Foreground="#34343D"
                   Typography.NumeralAlignment="Tabular" AutomationProperties.Name="남은 시간"/>
      </Viewbox>
    </DockPanel>
    <Border Background="#18000000" Height="3" Margin="1,6,1,0" CornerRadius="1.5" ClipToBounds="True">
      <Border x:Name="Elapsed" CornerRadius="1.5" RenderTransformOrigin="0,0">
        <Border.RenderTransform><ScaleTransform ScaleX="0"/></Border.RenderTransform>
      </Border>
    </Border>
  </StackPanel>
</Border>
'@)
$scheduleView.FindName('PomodoroHost').Child = $pomodoroView
$pomodoroToggle = $pomodoroView.FindName('Toggle')
$pomodoroMore = $pomodoroView.FindName('More')
$pomodoroMenu = $pomodoroMore.ContextMenu
$petCountdown = $pet.FindName('PetCountdown')
$pomodoroInputs = @($chat.FindName('FocusMinutes'), $chat.FindName('ShortMinutes'), $chat.FindName('LongMinutes'))
$pomodoro = @{
    Phase = 0
    Completed = 0
    Duration = 0
    Clock = [Diagnostics.Stopwatch]::new()
    Started = $false
    ShowBadge = $false
    LastSecond = -1
}

function Update-PomodoroDisplay {
    $seconds = [Math]::Max(0, [int][Math]::Ceiling($pomodoro.Duration - $pomodoro.Clock.Elapsed.TotalSeconds))
    if ($seconds -eq $pomodoro.LastSecond) { return }
    $pomodoro.LastSecond = $seconds
    $time = '{0:00}:{1:00}' -f [Math]::Floor($seconds / 60), ($seconds % 60)
    $pomodoroView.FindName('Time').Text = $time
    $pomodoroView.FindName('Elapsed').RenderTransform.ScaleX = 1.0 - $seconds / $pomodoro.Duration
    $label = if ($pomodoro.Started -and -not $pomodoro.Clock.IsRunning) { '멈춤' }
             elseif ($pomodoro.Phase -eq 0) { '집중' } else { '휴식' }
    $petCountdown.Content = "$label  $time"
}

function Update-PomodoroControls {
    $action = if ($pomodoro.Clock.IsRunning) { '일시정지' } elseif ($pomodoro.Started) { '이어하기' } else { '시작' }
    $pomodoroToggle.Content = $action
    $petCountdown.ToolTip = "뽀모도로 $action"
    $petCountdown.Visibility = if ($pomodoro.ShowBadge) { 'Visible' } else { 'Collapsed' }
    $pomodoro.LastSecond = -1
    Update-PomodoroDisplay
}

function Set-PomodoroPhase([int]$Phase) {
    $pomodoro.Clock.Reset()
    $pomodoro.Started = $false
    $pomodoro.Phase = $Phase
    $pomodoro.Duration = 60 * $script:pomodoroMinutes[$Phase]
    $pomodoroMenu.Items[1].IsEnabled = $Phase -ne 0
    $name = @('집중', '짧은 휴식', '긴 휴식')[$Phase]
    $round = if ($Phase -eq 0) { $pomodoro.Completed + 1 } else { $pomodoro.Completed }
    $pomodoroView.FindName('Phase').Text = "$name  $round/4"
    $palette = if ($Phase -eq 0) { '#FFF6F2','#FFE2D8','#933F30','#E9836C' } else { '#F3F5FF','#E3E8FD','#435696','#8A9ADB' }
    $brushes = [Windows.Media.BrushConverter]::new()
    $pomodoroView.Background = $brushes.ConvertFromString($palette[0])
    $pomodoroToggle.Background = $brushes.ConvertFromString($palette[1])
    $pomodoroToggle.Foreground = $brushes.ConvertFromString($palette[2])
    $petCountdown.Foreground = $pomodoroToggle.Foreground
    $pomodoroView.FindName('Elapsed').Background = $brushes.ConvertFromString($palette[3])
    Update-PomodoroControls
}

function Start-NextPomodoroFocus {
    if ($pomodoro.Completed -ge 4) { $pomodoro.Completed = 0 }
    Set-PomodoroPhase 0
}

function Update-Pomodoro {
    if (-not $pomodoro.Clock.IsRunning) { return }
    if ($pomodoro.Clock.Elapsed.TotalSeconds -lt $pomodoro.Duration) {
        Update-PomodoroDisplay
        return
    }
    # Only a fully elapsed focus counts. Wait for a click before the next interval.
    if ($pomodoro.Phase -eq 0) {
        $pomodoro.Completed++
        if ($pomodoro.Completed -eq 4) { Set-PomodoroPhase 2 } else { Set-PomodoroPhase 1 }
        $message = '쨔스! 집중 끝! {0}분 쉬어 가자~' -f ($pomodoro.Duration / 60)
    } else {
        Start-NextPomodoroFocus
        $message = '오 휴식 끝~ 다시 집중해 볼까?'
    }
    if ($pet.IsVisible -and -not $petSpeech.IsOpen) {
        Show-PetGreeting $message
    } elseif ($script:characterTray) {
        $script:characterTray.ShowBalloonTip(8000, '뽀모도로', $message, [Windows.Forms.ToolTipIcon]::Info)
    }
}

function Switch-Pomodoro {
    if ($pomodoro.Clock.IsRunning) {
        if ($pomodoro.Clock.Elapsed.TotalSeconds -ge $pomodoro.Duration) { Update-Pomodoro; return }
        $pomodoro.Clock.Stop()
    } else {
        $pomodoro.Started = $true
        $pomodoro.ShowBadge = $true
        $pomodoro.Clock.Start()
    }
    Update-PomodoroControls
}

$pomodoroToggle.Add_Click({ Switch-Pomodoro })
$petCountdown.Add_Click({ Switch-Pomodoro })
$pomodoroMore.Add_Click({
    $pomodoroMenu.PlacementTarget = $pomodoroMore
    $pomodoroMenu.IsOpen = $true
})
$pomodoroMenu.Items[0].Add_Click({
    $pomodoro.ShowBadge = $false
    Set-PomodoroPhase $pomodoro.Phase
})
$pomodoroMenu.Items[1].Add_Click({ if ($pomodoro.Phase -ne 0) { Start-NextPomodoroFocus } })
$pomodoroMenu.Items[2].Add_Click({
    $pomodoro.Completed = 0
    $pomodoro.ShowBadge = $false
    Set-PomodoroPhase 0
})
$pomodoroMenu.Items[4].Add_Click({
    $tabs.SelectedIndex = 2
    $chat.UpdateLayout()
    $chat.FindName('FocusSettings').BringIntoView()
    [void]$pomodoroInputs[0].Focus()
    $pomodoroInputs[0].SelectAll()
})
for ($i = 0; $i -lt 3; $i++) { $pomodoroInputs[$i].Text = [string]$script:pomodoroMinutes[$i] }
$chat.FindName('ApplyFocusTimes').Add_Click({
    $feedback = $chat.FindName('FocusFeedback')
    foreach ($field in $pomodoroInputs) {
        if ($field.Text.Trim() -notmatch '^[1-9][0-9]?$') {
            $feedback.Text = '각 시간에 1~99 사이의 정수를 적어 줘.'
            [void]$field.Focus()
            return
        }
    }
    $script:pomodoroMinutes = @($pomodoroInputs | ForEach-Object { [int]$_.Text })
    if (-not $pomodoro.Started) { Set-PomodoroPhase $pomodoro.Phase }
    $feedback.Text = if (-not (Save-Appearance -ReportResult)) { '시간을 적용했지만 다음 실행을 위해 저장하지 못했어.' }
                     elseif ($pomodoro.Started) { '저장했어. 다음 구간부터 적용할게.' }
                     else { '저장했어. 집중 4회 후에는 긴 휴식이야.' }
})
$petClock.Add_Tick({ if ($pomodoro.Clock.IsRunning) { Update-Pomodoro } })
Set-PomodoroPhase 0

$settingsPath = Join-Path $PSScriptRoot 'Appearance.json'
$customCharacterPath = Join-Path $PSScriptRoot 'CharacterImage.dat'
$characterNameField = $chat.FindName('CharacterName')
$characterStatus = $chat.FindName('CharacterStatus')
$script:characterName = '인직카와'
$script:useCustomCharacterImage = $false
$script:characterTray = $null
$script:characterTrayIcon = $null

function Update-CharacterTray {
    if (-not $script:characterTray -or -not $image.Source) { return }
    $visual = [Windows.Media.DrawingVisual]::new()
    $drawing = $visual.RenderOpen()
    try {
        $scale = 32 / [Math]::Max($image.Source.Width, $image.Source.Height)
        $width = $image.Source.Width * $scale
        $height = $image.Source.Height * $scale
        $drawing.DrawImage($image.Source, [Windows.Rect]::new((32 - $width) / 2, (32 - $height) / 2, $width, $height))
    } finally { $drawing.Close() }
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new(32, 32, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $png = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $payload = [IO.MemoryStream]::new()
    $stream = [IO.MemoryStream]::new()
    $writer = [IO.BinaryWriter]::new($stream)
    try {
        $png.Save($payload)
        # ICO header plus one 32px PNG image.
        $writer.Write([byte[]](0,0,1,0,1,0,32,32,0,0,1,0,32,0))
        $writer.Write([int]$payload.Length)
        $writer.Write([int]22)
        $writer.Write($payload.ToArray())
        $stream.Position = 0
        $sourceIcon = [Drawing.Icon]::new($stream)
        try { $icon = $sourceIcon.Clone() } finally { $sourceIcon.Dispose() }
        $script:characterTray.Text = $script:characterName
        $script:characterTray.Icon = $icon
        if ($script:characterTrayIcon) { $script:characterTrayIcon.Dispose() }
        $script:characterTrayIcon = $icon
    } finally { $writer.Dispose(); $payload.Dispose() }
}

function Open-CharacterFromTray {
    if (-not $pet.IsVisible) { $pet.Show() }
    Show-Chat
}

function Start-CharacterTray {
    $script:characterTray = [Windows.Forms.NotifyIcon]::new()
    $menu = [Windows.Forms.ContextMenuStrip]::new()
    $menu.Items.Add('인직카와 열기').Add_Click({ Open-CharacterFromTray })
    $menu.Items.Add('일정 열기').Add_Click({ $tabs.SelectedItem = $scheduleTab; Open-CharacterFromTray })
    $menu.Items.Add('종료').Add_Click({ $pet.Close() })
    $script:characterTray.ContextMenuStrip = $menu
    $script:characterTray.Add_MouseClick({
        param($sender, $event)
        if ($event.Button -eq [Windows.Forms.MouseButtons]::Left) { Open-CharacterFromTray }
    })
    try { Update-CharacterTray }
    catch { $script:characterTray.Icon = [Drawing.SystemIcons]::Application }
    $script:characterTray.Visible = $true
}

function Stop-CharacterTray {
    if ($script:characterTray) {
        $script:characterTray.Visible = $false
        $script:characterTray.ContextMenuStrip.Dispose()
        $script:characterTray.Dispose()
        $script:characterTray = $null
    }
    if ($script:characterTrayIcon) { $script:characterTrayIcon.Dispose(); $script:characterTrayIcon = $null }
}
$fontChoice = $chat.FindName('FontChoice')
$petChoice = $chat.FindName('PetChoice')
$windowChoice = $chat.FindName('WindowChoice')
$expandChat = $chat.FindName('ExpandChat')
$resizeTopLeft = $chat.FindName('ResizeTopLeft')
$resizeBottomRight = $chat.FindName('ResizeBottomRight')
$script:chatWidth = 384.0
$script:chatHeight = 388.0
$script:chatExpanded = $false
$script:plannerWidth = 0.0
$script:plannerHeight = 0.0
$script:summaryOrder = @()
$script:pomodoroMinutes = @(25,5,15)
$script:changingWindowChoice = $false
$fontChoice.SelectedIndex = 1
$petChoice.SelectedIndex = 1
$windowChoice.SelectedIndex = 1
$providerChoice.SelectedIndex = 0
if ([IO.File]::Exists($settingsPath)) {
    try {
        $settings = [IO.File]::ReadAllText($settingsPath) | ConvertFrom-Json
        if ([int]$settings.font -in 0, 1, 2, 3) { $fontChoice.SelectedIndex = [int]$settings.font }
        if ([int]$settings.pet -in 0, 1, 2, 3) { $petChoice.SelectedIndex = [int]$settings.pet }
        if ($null -ne $settings.window -and [int]$settings.window -in 0, 1, 2) { $windowChoice.SelectedIndex = [int]$settings.window }
        if ($settings.window -eq 3 -and [double]$settings.width -ge 320 -and [double]$settings.width -lt 20000 -and
            [double]$settings.height -ge 300 -and [double]$settings.height -lt 20000) {
            $script:chatWidth = [double]$settings.width
            $script:chatHeight = [double]$settings.height
            $windowChoice.SelectedIndex = 3
        }
        $script:summaryOrder = @($settings.summaryOrder)
        if (@($settings.pomodoroMinutes).Count -eq 3 -and
            @($settings.pomodoroMinutes | Where-Object { [string]$_ -match '^[1-9][0-9]?$' }).Count -eq 3) {
            $script:pomodoroMinutes = [int[]]$settings.pomodoroMinutes
        }
        if ($settings.plannerWidth -ge 320 -and $settings.plannerHeight -ge 300) {
            $script:plannerWidth = [double]$settings.plannerWidth
            $script:plannerHeight = [double]$settings.plannerHeight
        }
        if ($settings.provider -eq 'Ollama') { $providerChoice.SelectedIndex = 1 }
        $savedName = ([string]$settings.characterName).Trim()
        if ($savedName -and $savedName.Length -le 24 -and $savedName -notmatch '\p{Cc}') { $script:characterName = $savedName }
        $script:useCustomCharacterImage = $settings.useCustomCharacterImage -eq $true
    } catch { }
}

function Get-CharacterInstructions {
    # Codex receives this as a quoted option.
    $promptName = $script:characterName.Replace([char]34, [char]0x201D).Replace([char]39, [char]0x2019)
    return "캐릭터 이름은 $promptName 이야. $persona"
}

function Set-CharacterName([string]$Name) {
    $name = $Name.Trim()
    if (-not $name -or $name.Length -gt 24 -or $name -match '\p{Cc}') { throw '캐릭터 이름을 한 줄로 24자 이내로 적어 줘.' }
    $script:characterName = $name
    $characterNameField.Text = $name
    $chat.FindName('ChatTitle').Text = $name
    $chat.Title = "$name 채팅"
    $pet.Title = $name
    if ($script:characterTray) { $script:characterTray.Text = $name }
    [Windows.Automation.AutomationProperties]::SetName($image, "$name 캐릭터")
    [Windows.Automation.AutomationProperties]::SetName($openCodexThread, "$name 대화 열기")
    foreach ($bubble in $messages.Children) {
        if ($bubble.Child -is [Windows.Controls.StackPanel] -and $bubble.Child.Children[0].Tag -eq 'CharacterCaption') {
            $bubble.Child.Children[0].Text = $name
        }
    }
}

function Read-CharacterImageBytes([string]$Path) {
    $file = [IO.FileInfo]::new($Path)
    if (-not $file.Exists -or $file.Length -le 0 -or $file.Length -gt 25MB) { throw '25MB 이하의 이미지 파일을 골라 줘.' }
    return ,([IO.File]::ReadAllBytes($file.FullName))
}

function ConvertTo-CharacterImage([byte[]]$Bytes) {
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    try {
        $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
        $bitmap.BeginInit()
        $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.DecodePixelWidth = 512
        $bitmap.StreamSource = $stream
        $bitmap.EndInit()
        $bitmap.Freeze()
        return $bitmap
    } finally { $stream.Dispose() }
}

# Workday speech is local to the pet and separate from chat and saved tasks.
$script:petGreetings = @{
    '09:00' = '오 오늘도 활기차버리고'
    '11:50' = '식사 맛있게 하고~'
    '17:50' = '오 퇴근준비 하시고~'
}
$script:greetingStampPath = Join-Path $PSScriptRoot 'LastPetGreeting.txt'
$script:lastPetGreeting = ''
try {
    if ([IO.File]::Exists($script:greetingStampPath)) {
        $script:lastPetGreeting = [IO.File]::ReadAllText($script:greetingStampPath).Trim()
    }
} catch { }

$petSpeech = [Windows.Markup.XamlReader]::Parse(@'
<Popup xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
       xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
       Placement="Top" StaysOpen="True" AllowsTransparency="True" PopupAnimation="Fade"
       Focusable="False" IsHitTestVisible="False">
  <Grid Margin="4" UseLayoutRounding="True" IsHitTestVisible="False">
    <Grid.Effect><DropShadowEffect BlurRadius="8" Color="#5C5C76" Opacity="0.16" ShadowDepth="1"/></Grid.Effect>
    <Border x:Name="SpeechCard" Padding="15,10" CornerRadius="16" Background="#FFFFFD" BorderBrush="#CDD5F2" BorderThickness="1" Margin="0,0,0,9">
      <TextBlock x:Name="SpeechLine" FontFamily="Malgun Gothic" FontSize="14" FontWeight="SemiBold"
                 Foreground="#35374C" TextOptions.TextFormattingMode="Display"/>
    </Border>
    <Path x:Name="SpeechTip" Data="M 0,0 L 9,10 L 18,0" Stroke="#CDD5F2" Fill="#FFFFFD"
          StrokeLineJoin="Round" HorizontalAlignment="Center" VerticalAlignment="Bottom"/>
  </Grid>
</Popup>
'@)
$petSpeech.PlacementTarget = $image
$speechTimer = [Windows.Threading.DispatcherTimer]::new()
$speechTimer.Interval = [TimeSpan]::FromSeconds(15)
$speechTimer.Add_Tick({ Hide-PetGreeting })

function Hide-PetGreeting {
    $speechTimer.Stop()
    $petSpeech.IsOpen = $false
}

function Show-PetGreeting([string]$Line) {
    Hide-PetGreeting
    $petSpeech.FindName('SpeechLine').Text = $Line
    # Measure the line before opening. A previously closed Popup can retain its old size.
    $lineControl = $petSpeech.FindName('SpeechLine')
    $lineControl.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
    $card = $petSpeech.FindName('SpeechCard')
    $width = $lineControl.DesiredSize.Width + $card.Padding.Left + $card.Padding.Right + $card.BorderThickness.Left + $card.BorderThickness.Right + $petSpeech.Child.Margin.Left + $petSpeech.Child.Margin.Right
    $petSpeech.HorizontalOffset = ($image.ActualWidth - $width) / 2
    $below = $pet.Top - [Windows.SystemParameters]::WorkArea.Top -lt 64
    $tip = $petSpeech.FindName('SpeechTip')
    $tip.RenderTransformOrigin = [Windows.Point]::new(0.5,0.5)
    if ($below) {
        $petSpeech.Placement = 'Bottom'
        $petSpeech.FindName('SpeechCard').Margin = [Windows.Thickness]::new(0,9,0,0)
        $tip.VerticalAlignment = 'Top'
        $tip.RenderTransform = [Windows.Media.ScaleTransform]::new(1,-1)
    } else {
        $petSpeech.Placement = 'Top'
        $petSpeech.FindName('SpeechCard').Margin = [Windows.Thickness]::new(0,0,0,9)
        $tip.VerticalAlignment = 'Bottom'
        $tip.RenderTransform = [Windows.Media.Transform]::Identity
    }
    $petSpeech.IsOpen = $true
    $speechTimer.Start()
}

function Update-PetExpression([DateTime]$Now) {
    $source = $script:normalPetImage
    if ($script:eveningPetImage -and ($Now.Hour -ge 18 -or $Now.Hour -lt 9)) {
        $source = $script:eveningPetImage
    }
    if ($source -and $image.Source -ne $source) {
        $image.Source = $source
        try { Update-CharacterTray } catch { }
    }
}

function Update-PetRoutine([DateTime]$Now) {
    Update-PetExpression $Now
    if (-not $pet.IsVisible -or $Now.DayOfWeek -in 'Saturday','Sunday') { return }
    $minute = $Now.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    $line = $script:petGreetings[$minute]
    if (-not $line) { return }
    $stamp = $Now.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    if ($script:lastPetGreeting -eq $stamp) { return }
    Show-PetGreeting $line
    $script:lastPetGreeting = $stamp
    try { [IO.File]::WriteAllText($script:greetingStampPath, $stamp) } catch { }
}

$petClock = [Windows.Threading.DispatcherTimer]::new()
$petClock.Interval = [TimeSpan]::FromSeconds(1)
$petClock.Add_Tick({ Update-PetRoutine ([DateTime]::Now) })
$pet.Add_ContentRendered({
    Update-PetRoutine ([DateTime]::Now)
    $petClock.Start()
})
$pet.Add_IsVisibleChanged({ if (-not $pet.IsVisible) { Hide-PetGreeting } })
$pet.Add_LocationChanged({ if ($petSpeech.IsOpen) { Hide-PetGreeting } })
$pet.Add_Closed({ $petClock.Stop(); Hide-PetGreeting })

function Set-CustomCharacterImage([string]$Path) {
    $bytes = Read-CharacterImageBytes $Path
    $bitmap = ConvertTo-CharacterImage $bytes
    $temp = $customCharacterPath + '.tmp'
    try {
        [IO.File]::WriteAllBytes($temp, $bytes)
        if ([IO.File]::Exists($customCharacterPath)) { [IO.File]::Replace($temp, $customCharacterPath, [NullString]::Value) }
        else { [IO.File]::Move($temp, $customCharacterPath) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
    $script:normalPetImage = $bitmap
    $script:eveningPetImage = $null
    $script:useCustomCharacterImage = $true
    Update-PetExpression ([DateTime]::Now)
}

function Set-DefaultCharacterImage {
    $legacyPath = Join-Path $PSScriptRoot 'Injikawa.png'
    $eveningPath = Join-Path $PSScriptRoot 'Injikawa.AfterHours.png'
    $script:normalPetImage = $defaultCharacterImage
    $script:eveningPetImage = $null
    if ([IO.File]::Exists($legacyPath)) {
        try {
            $script:normalPetImage = ConvertTo-CharacterImage (Read-CharacterImageBytes $legacyPath)
            if ([IO.File]::Exists($eveningPath)) {
                $script:eveningPetImage = ConvertTo-CharacterImage (Read-CharacterImageBytes $eveningPath)
            }
        } catch { }
    }
    Update-PetExpression ([DateTime]::Now)
}

function Read-ChatSizePreset {
    if (-not $windowChoice.SelectedItem.Tag) { return }
    $size = $windowChoice.SelectedItem.Tag.Split(',')
    $script:chatWidth = [double]$size[0]
    $script:chatHeight = [double]$size[1]
}

function Set-ChatPlacement {
    $area = [Windows.SystemParameters]::WorkArea
    if ($script:chatExpanded) {
        $chat.Width = $area.Width
        $chat.Height = $area.Height
        $chat.Left = $area.Left
        $chat.Top = $area.Top
        return
    }
    $width = $script:chatWidth
    $height = $script:chatHeight
    if ($tabs.SelectedItem -eq $scheduleTab) {
        $width = if ($script:plannerWidth) { $script:plannerWidth } else { [Math]::Max(1140.0, $width) }
        $height = if ($script:plannerHeight) { $script:plannerHeight } else { [Math]::Max(750.0, $height) }
    }
    $chat.Width = [Math]::Min($width, $area.Width)
    $chat.Height = [Math]::Min($height, $area.Height)
    if ([double]::IsNaN($pet.Left) -or [double]::IsNaN($pet.Top)) {
        $chat.Left = $area.Left + ($area.Width - $chat.Width) / 2
        $chat.Top = $area.Top + ($area.Height - $chat.Height) / 2
        return
    }
    $chat.Left = [Math]::Max($area.Left, [Math]::Min($pet.Left + ($pet.Width - $chat.Width) / 2, $area.Right - $chat.Width))
    $top = $pet.Top - $chat.Height - 3
    if ($top -lt $area.Top) { $top = $pet.Top + $pet.Height + 3 }
    $chat.Top = [Math]::Max($area.Top, [Math]::Min($top, $area.Bottom - $chat.Height))
}

function Resize-Chat([double]$Horizontal, [double]$Vertical, [bool]$FromTopLeft) {
    if ($script:chatExpanded) { return }
    $area = [Windows.SystemParameters]::WorkArea
    if ($FromTopLeft) {
        $right = [Math]::Min($chat.Left + $chat.Width, $area.Right)
        $bottom = [Math]::Min($chat.Top + $chat.Height, $area.Bottom)
        $chat.Width = [Math]::Min([Math]::Max(320, $chat.Width - $Horizontal), $right - $area.Left)
        $chat.Height = [Math]::Min([Math]::Max(300, $chat.Height - $Vertical), $bottom - $area.Top)
        $chat.Left = $right - $chat.Width
        $chat.Top = $bottom - $chat.Height
    } else {
        $chat.Width = [Math]::Min([Math]::Max(320, $chat.Width + $Horizontal), $area.Right - $chat.Left)
        $chat.Height = [Math]::Min([Math]::Max(300, $chat.Height + $Vertical), $area.Bottom - $chat.Top)
    }
}

function Toggle-ExpandedChat {
    $script:chatExpanded = -not $script:chatExpanded
    $expandChat.Content = if ($script:chatExpanded) { '❐' } else { '□' }
    $expandChat.ToolTip = if ($script:chatExpanded) { '창 크기 복원' } else { '창 최대화' }
    [Windows.Automation.AutomationProperties]::SetName($expandChat, [string]$expandChat.ToolTip)
    $resizeTopLeft.Visibility = $resizeBottomRight.Visibility = if ($script:chatExpanded) { 'Collapsed' } else { 'Visible' }
    Set-ChatPlacement
}

function Apply-Appearance {
    $chat.FontSize = [double]$fontChoice.SelectedItem.Tag
    $size = [double]$petChoice.SelectedItem.Tag
    $center = $pet.Left + ($pet.Width / 2)
    $bottom = $pet.Top + $pet.Height
    $pet.Width = $size
    $pet.Height = $size
    if (-not [double]::IsNaN($center)) {
        $area = [Windows.SystemParameters]::WorkArea
        $pet.Left = [Math]::Max($area.Left, [Math]::Min($center - $size / 2, $area.Right - $size))
        $pet.Top = [Math]::Max($area.Top, [Math]::Min($bottom - $size, $area.Bottom - $size))
    }
}

function Save-Appearance([switch]$ReportResult) {
    $cfg = @{
        font = $fontChoice.SelectedIndex
        pet = $petChoice.SelectedIndex
        window = $windowChoice.SelectedIndex
        plannerWidth = $script:plannerWidth
        plannerHeight = $script:plannerHeight
        summaryOrder = $script:summaryOrder
        pomodoroMinutes = $script:pomodoroMinutes
        width = $script:chatWidth
        height = $script:chatHeight
        provider = $providerChoice.SelectedItem.Tag
        characterName = $script:characterName
        useCustomCharacterImage = $script:useCustomCharacterImage
    } | ConvertTo-Json -Compress
    try { [IO.File]::WriteAllText($settingsPath, $cfg, [Text.UTF8Encoding]::new($false)) }
    catch {
        if ($ReportResult) { return $false }
        $chat.FindName('ShortcutStatus').Text = '설정을 적용했어. 다음 실행에 쓸 설정은 저장하지 못했어.'
    }
    if ($ReportResult) { return $true }
}

function Save-CustomChatSize {
    if ($script:chatExpanded) { return }
    if ($tabs.SelectedItem -eq $scheduleTab) {
        $script:plannerWidth = $chat.Width
        $script:plannerHeight = $chat.Height
        Save-Appearance
        return
    }
    $script:chatWidth = $chat.Width
    $script:chatHeight = $chat.Height
    $script:changingWindowChoice = $true
    try { $windowChoice.SelectedIndex = 3 }
    finally { $script:changingWindowChoice = $false }
    Save-Appearance
}

function Toggle-Companion {
    if ($pet.IsVisible) { $chat.Hide(); $pet.Hide() }
    else { $pet.Show(); Show-Chat }
}

Apply-Appearance
Read-ChatSizePreset
Set-ChatPlacement
Set-CharacterName $script:characterName
Set-DefaultCharacterImage
if ($script:useCustomCharacterImage) {
    try {
        $script:normalPetImage = ConvertTo-CharacterImage (Read-CharacterImageBytes $customCharacterPath)
        $script:eveningPetImage = $null
        Update-PetExpression ([DateTime]::Now)
    }
    catch {
        $script:useCustomCharacterImage = $false
        $characterStatus.Text = '저장된 이미지를 읽지 못했어. 이미지를 다시 골라 줘.'
    }
}
$chat.FindName('SaveCharacterName').Add_Click({
    try {
        Set-CharacterName $characterNameField.Text
        Save-Appearance
        $characterStatus.Text = '이름을 바꿨어.'
    } catch { $characterStatus.Text = '캐릭터 이름을 한 줄로 24자 이내로 적어 줘.' }
})
$chat.FindName('ChooseCharacterImage').Add_Click({
    $dialog = [Microsoft.Win32.OpenFileDialog]::new()
    $dialog.Title = '캐릭터 이미지 고르기'
    $dialog.Filter = '이미지 (*.png;*.jpg;*.jpeg;*.bmp)|*.png;*.jpg;*.jpeg;*.bmp'
    if (-not $dialog.ShowDialog($chat)) { return }
    try {
        Set-CustomCharacterImage $dialog.FileName
        Save-Appearance
        $characterStatus.Text = '캐릭터 이미지를 바꿨어.'
    } catch { $characterStatus.Text = '이미지를 적용하지 못했어. 25MB 이하의 PNG, JPG, BMP 파일을 골라 줘.' }
})
$chat.FindName('ResetCharacter').Add_Click({
    Set-CharacterName '인직카와'
    Set-DefaultCharacterImage
    $script:useCustomCharacterImage = $false
    Save-Appearance
    $characterStatus.Text = '기본 캐릭터로 돌아왔어.'
})
$fontChoice.Add_SelectionChanged({ Apply-Appearance; Save-Appearance })
$petChoice.Add_SelectionChanged({ Apply-Appearance; Save-Appearance })
$windowChoice.Add_SelectionChanged({
    if ($script:changingWindowChoice) { return }
    Read-ChatSizePreset
    Set-ChatPlacement
    Save-Appearance
})
$providerChoice.Add_SelectionChanged({ Save-Appearance })
$expandChat.Add_Click({ Toggle-ExpandedChat })
$resizeTopLeft.Add_DragDelta({ param($sender, $event) Resize-Chat $event.HorizontalChange $event.VerticalChange $true })
$resizeBottomRight.Add_DragDelta({ param($sender, $event) Resize-Chat $event.HorizontalChange $event.VerticalChange $false })
$resizeTopLeft.Add_DragCompleted({ Save-CustomChatSize })
$resizeBottomRight.Add_DragCompleted({ Save-CustomChatSize })
$chat.FindName('ChatTitle').Add_MouseLeftButtonDown({
    param($sender, $event)
    if (-not $script:chatExpanded) { $chat.DragMove() }
})

$script:windowHandle = [IntPtr]::Zero
$script:registered = $false
$script:hotkeyType = $null
$script:shortcutLabel = ''
$pet.Add_SourceInitialized({
    try {
        $script:hotkeyType = 'InjikawaDesktop.Hotkey' -as [type]
        if (-not $script:hotkeyType) {
            $script:hotkeyType = Add-Type -PassThru -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace InjikawaDesktop {
    public static class Hotkey {
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UnregisterHotKey(IntPtr hwnd, int id);
    }
}
'@
        }
        $script:windowHandle = [Windows.Interop.WindowInteropHelper]::new($pet).Handle
        $source = [Windows.Interop.HwndSource]::FromHwnd($script:windowHandle)
        $script:hotkeyHook = [Windows.Interop.HwndSourceHook]{
            param($hwnd, $message, $wParam, $lParam, [ref]$handled)
            if ($message -eq 0x0312 -and $wParam.ToInt32() -eq 21980) {
                try { Toggle-Companion; $handled.Value = $true } catch { }
            }
            return [IntPtr]::Zero
        }
        $source.AddHook($script:hotkeyHook)
        foreach ($shortcut in @(@{ Modifiers = 0x4003; Key = 0x49; Label = 'Ctrl+Alt+I' }, @{ Modifiers = 0x4007; Key = 0x49; Label = 'Ctrl+Alt+Shift+I' }, @{ Modifiers = 0x4003; Key = 0x79; Label = 'Ctrl+Alt+F10' })) {
            if ($script:hotkeyType::RegisterHotKey($script:windowHandle, 21980, $shortcut.Modifiers, $shortcut.Key)) {
                $script:registered = $true
                $script:shortcutLabel = $shortcut.Label
                $chat.FindName('ShortcutStatus').Text = $shortcut.Label + '로 캐릭터 숨기기 · 다시 보이기'
                $hideItem.Header = '숨기기 (' + $shortcut.Label + ')'
                Write-Host ('Shortcut: ' + $shortcut.Label)
                break
            }
        }
        if (-not $script:registered) { Write-Warning ('Hotkey registration returned ' + [Runtime.InteropServices.Marshal]::GetLastWin32Error()) }
    } catch { $script:registered = $false; Write-Warning ('Hotkey setup: ' + $_.Exception.Message) }
    if (-not $script:registered) { $chat.FindName('ShortcutStatus').Text = '단축키를 등록하지 못했어. 시작 메뉴에서 인직카와를 열 수 있어.' }
})
$pet.Add_Closed({
    if ($script:registered) { [void]$script:hotkeyType::UnregisterHotKey($script:windowHandle, 21980) }
})

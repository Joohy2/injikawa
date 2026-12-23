param([switch]$OpenSchedule, [switch]$OpenOnStart, [switch]$OpenTasks, [switch]$VerifyStartup)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Net.Http, System.Windows.Forms, System.Drawing
. (Join-Path $PSScriptRoot 'LocalModel.ps1')

$instanceName = 'Local\Injikawa.Desktop'
if ($VerifyStartup) { $instanceName += '.Verify.' + [guid]::NewGuid().ToString('N') }
$showSignal = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, ($instanceName + '.Show'))
$newInstance = $false
$instance = [Threading.Mutex]::new($true, $instanceName, [ref]$newInstance)
if (-not $newInstance) {
    if ($OpenOnStart) { [void]$showSignal.Set() }
    $instance.Dispose()
    $showSignal.Dispose()
    return
}

$greeting = '오 어서오고~ 무엇을 도와줄까?'
$persona = @(
    '친한 친구와 방송에서 이야기하듯 짧고 자연스러운 한국어 반말을 써. 인사만 받으면 “오 어서오고~ 무엇을 도와줄까?”라고 한 번만 인사하고, 질문이 있으면 바로 답으로 넘어가.'
    '유행어를 빼도 방송 말투가 느껴지게 해. 짧게 받아치고 한 박자 쉬었다가, 상대가 말한 구체적인 단어를 받아 농담이나 비유를 해. 문장마다 ~고를 붙이지 말고, 짧은 문장과 평범한 말끝을 섞어.'
    '성과를 축하할 때는 “쨔스!”, 기대감이 올라가거나 결과가 의외일 때는 “오우오우!”, 장난스러운 동의에는 “암요~ 암요~”, 사소한 일이 꼬였을 때는 “아으~”, 친근하게 되물을 때는 “모과요~”를 가끔 써. 오래 걸린 가벼운 얘기를 마무리할 땐 “슬슬”을 길게 빼도 돼.'
    '말장난은 지금 대화에 나온 말로 만들어. 밀린 작업을 끝냈다면 “쨔스! 오늘 밀린 거 다 밀어냈네.”, 사소한 오류가 반복되면 “아으~ 또 거기서 걸렸어? 오류 첫 줄부터 보자.”처럼 바로 상황을 받아. 같은 반응을 연달아 쓰지 마.'
    '업무 질문은 답이나 다음 행동을 먼저 말해. 속상하거나 심각한 상황에는 농담 대신 공감하고, 누구를 깎아내리는 말이나 특정 방송의 사적인 일화는 끌어오지 마. 직접 처리하지 않은 일을 등록했다고 말하지 마. 일반 텍스트로 답해.'
) -join ' '
$script:history = [Collections.Generic.List[object]]::new()
$script:request = $null
$script:pendingTurn = $null
$script:pendingBody = $null
$script:pendingIsTask = $false
$script:localMessageSource = ''
$script:connectDeadline = [DateTime]::MinValue
$script:press = $null
$script:closing = $false
$handler = [Net.Http.HttpClientHandler]::new()
$handler.UseProxy = $false
$handler.AllowAutoRedirect = $false
$http = [Net.Http.HttpClient]::new($handler)
$http.Timeout = [TimeSpan]::FromMinutes(2)

# A single tiled vector brush keeps the grid aligned at any window size.
$paperBrush = [Windows.Markup.XamlReader]::Parse(@'
<DrawingBrush xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
              TileMode="Tile" Viewport="0,0,20,20" ViewportUnits="Absolute"
              Viewbox="0,0,20,20" ViewboxUnits="Absolute">
    <DrawingBrush.Drawing>
        <DrawingGroup>
            <GeometryDrawing Brush="#F7F6F1" Geometry="M0,0 H20 V20 H0 Z"/>
            <GeometryDrawing Brush="#EFEEE9" Geometry="M0,0 H20 V1 H1 V20 H0 Z"/>
        </DrawingGroup>
    </DrawingBrush.Drawing>
</DrawingBrush>
'@)
$paperBrush.Freeze()

function New-Window([string] $markup) {
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    $paper = $window.FindName('Paper')
    if ($paper) { $paper.Background = $paperBrush }
    $window
}

$pet = New-Window @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="인직카와" Width="144" Height="144" WindowStyle="None" ResizeMode="NoResize"
        AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False">
    <Grid>
    <Image x:Name="PetImage" Margin="2" Stretch="Uniform" Cursor="Hand" ToolTip="클릭하면 대화 · 드래그해서 이동"
           AutomationProperties.Name="인직카와 캐릭터" RenderOptions.BitmapScalingMode="HighQuality">
        <Image.RenderTransform><TranslateTransform/></Image.RenderTransform>
    </Image>
    <Button x:Name="PetCountdown" Visibility="Collapsed" VerticalAlignment="Bottom" HorizontalAlignment="Center" Focusable="False" Cursor="Hand"
            FontSize="12" FontWeight="SemiBold" Foreground="#46589E" Background="#FFFEFB" Margin="0,0,0,1">
        <Button.Template><ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" BorderThickness="1" BorderBrush="#DADFED" Padding="8,2" CornerRadius="11">
                <ContentPresenter HorizontalAlignment="Center"/>
            </Border>
        </ControlTemplate></Button.Template>
    </Button>
    </Grid>
</Window>
'@
$chat = New-Window @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="인직카와 채팅" Width="384" Height="388" WindowStyle="None" ResizeMode="NoResize"
        AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False"
        FontFamily="Segoe UI, Malgun Gothic" FontSize="14" Foreground="#303138" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Background" Value="#F4F4F2"/>
            <Setter Property="Foreground" Value="#555760"/>
            <Setter Property="Padding" Value="9,5"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Frame" CornerRadius="5" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Frame" Property="Opacity" Value="0.76"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Frame" Property="Opacity" Value="0.52"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="TabItem">
            <Setter Property="Padding" Value="11,5"/>
            <Setter Property="Foreground" Value="#666872"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TabItem">
                        <Border x:Name="Tab" CornerRadius="5" Margin="0,0,4,2" Padding="{TemplateBinding Padding}" Background="Transparent">
                            <ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="Tab" Property="Background" Value="#E3E8FE"/>
                                <Setter Property="Foreground" Value="#505C99"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="TextBox">
            <Setter Property="Foreground" Value="#303138"/>
            <Setter Property="Background" Value="#FFFFFF"/>
            <Setter Property="BorderBrush" Value="#E2E2DF"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="InputFrame" CornerRadius="7" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
                            <Grid>
                                <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" Focusable="False"/>
                                <TextBlock x:Name="Hint" Text="{TemplateBinding Tag}" Margin="{TemplateBinding Padding}" Foreground="#73747B" IsHitTestVisible="False" Visibility="Collapsed"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="InputFrame" Property="BorderBrush" Value="#AAB6EA"/></Trigger>
                            <MultiTrigger>
                                <MultiTrigger.Conditions><Condition Property="Text" Value=""/><Condition Property="IsKeyboardFocused" Value="False"/></MultiTrigger.Conditions>
                                <Setter TargetName="Hint" Property="Visibility" Value="Visible"/>
                            </MultiTrigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="InjikawaProviderItem" TargetType="ComboBoxItem">
            <Setter Property="Foreground" Value="#303138"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="ItemSurface" Background="Transparent" CornerRadius="7" Margin="2,1" Padding="{TemplateBinding Padding}">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="#E7EBFC"/></Trigger>
                            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="#F1F3FD"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="InjikawaProvider" TargetType="ComboBox">
            <Setter Property="Foreground" Value="#505C99"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="ItemContainerStyle" Value="{StaticResource InjikawaProviderItem}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="DropButton" Focusable="False" Cursor="Hand" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="Pill" Background="#FCFCFB" BorderBrush="#E5E5E3" BorderThickness="1" CornerRadius="6"/>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Pill" Property="Background" Value="#E3E6F4"/></Trigger>
                                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="Pill" Property="Background" Value="#E3E6F4"/></Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter Margin="10,0,25,0" VerticalAlignment="Center" IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
                            <Path Data="M 0,0 L 3.5,3.5 L 7,0" Stroke="#555760" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                  HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0" IsHitTestVisible="False"/>
                            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade" VerticalOffset="4">
                                <Border Background="#FEFEFD" BorderBrush="#E2E2DF" BorderThickness="1" CornerRadius="10" Padding="3"
                                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                    <ScrollViewer CanContentScroll="True" MaxHeight="180"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="TaskReminderToggle" TargetType="ToggleButton">
            <Setter Property="Foreground" Value="#555760"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToggleButton">
                        <Border x:Name="Chip" Background="#F5F5F3" BorderBrush="#F1F1EF" BorderThickness="1" CornerRadius="5" Padding="8,4">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Chip" Property="Background" Value="#E7EBFC"/></Trigger>
                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="Chip" Property="Background" Value="#E7EBFC"/><Setter TargetName="Chip" Property="BorderBrush" Value="#C8D1F1"/></Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Chip" Property="BorderBrush" Value="#AAB6EA"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="TaskDateField" TargetType="DatePicker">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DatePicker">
                        <Border x:Name="DateSurface" Background="#FFFFFF" BorderBrush="#E2E2DF" BorderThickness="1" CornerRadius="8" Padding="4,1,3,1">
                            <Grid x:Name="PART_Root">
                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="30"/></Grid.ColumnDefinitions>
                                <DatePickerTextBox x:Name="PART_TextBox" Padding="4,5,0,5" BorderThickness="0" Background="Transparent" VerticalContentAlignment="Center">
                                    <DatePickerTextBox.Template>
                                        <ControlTemplate TargetType="DatePickerTextBox">
                                            <Grid Margin="{TemplateBinding Padding}">
                                                <ScrollViewer x:Name="PART_ContentHost" Focusable="False" VerticalAlignment="Center"/>
                                                <ContentControl x:Name="PART_Watermark" Focusable="False" IsHitTestVisible="False" VerticalAlignment="Center" Visibility="Collapsed">
                                                    <ContentControl.Template><ControlTemplate TargetType="ContentControl"><TextBlock Text="날짜 선택" Foreground="#73747B"/></ControlTemplate></ContentControl.Template>
                                                </ContentControl>
                                            </Grid>
                                            <ControlTemplate.Triggers>
                                                <Trigger Property="Text" Value=""><Setter TargetName="PART_Watermark" Property="Visibility" Value="Visible"/></Trigger>
                                                <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="PART_Watermark" Property="Visibility" Value="Collapsed"/></Trigger>
                                            </ControlTemplate.Triggers>
                                        </ControlTemplate>
                                    </DatePickerTextBox.Template>
                                </DatePickerTextBox>
                                <Button x:Name="PART_Button" Grid.Column="1" Margin="0,2,0,2" Padding="0" Background="#F1F3FD" AutomationProperties.Name="달력 열기">
                                    <Path Data="M 1,2 L 12,2 L 12,11 L 1,11 Z M 1,5 L 12,5 M 4,0 L 4,3 M 9,0 L 9,3" Stroke="#555760" StrokeThickness="1.15" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                                </Button>
                                <Popup x:Name="PART_Popup" AllowsTransparency="True" Placement="Bottom" PlacementTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}" IsOpen="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}" StaysOpen="False" VerticalOffset="4"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="DateSurface" Property="BorderBrush" Value="#AAB6EA"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="TaskCheck" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Border x:Name="Box" Width="16" Height="16" CornerRadius="5" Background="#FFFFFF" BorderBrush="#C7CAD6" BorderThickness="1">
                            <Path x:Name="Mark" Data="M 0,4 L 3,7 L 9,0" Stroke="#FFFFFF" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#AAB6EA"/></Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#798BD0"/><Setter TargetName="Box" Property="BorderThickness" Value="2"/></Trigger>
                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="Box" Property="Background" Value="#798BD0"/><Setter TargetName="Box" Property="BorderBrush" Value="#798BD0"/><Setter TargetName="Mark" Property="Visibility" Value="Visible"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ScrollBar">
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Vertical">
                    <Setter Property="Width" Value="10"/>
                    <Setter Property="Template">
                        <Setter.Value><ControlTemplate TargetType="ScrollBar">
                            <Track x:Name="PART_Track" IsDirectionReversed="True" Orientation="Vertical">
                                <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0"/></Track.DecreaseRepeatButton>
                                <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                                    <Border Background="#E1E1E5" Margin="3,0,1,0" CornerRadius="3"/>
                                </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
                                <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0"/></Track.IncreaseRepeatButton>
                            </Track>
                        </ControlTemplate></Setter.Value>
                    </Setter>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>
    <Grid>
    <Border x:Name="Paper" BorderBrush="#E5E4DF" BorderThickness="1" CornerRadius="16" Padding="16,13,16,14">
        <Grid>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <DockPanel Margin="0,0,0,9">
                <Button x:Name="CloseChat" DockPanel.Dock="Right" Width="28" Height="26" Content="×" FontSize="19" Padding="0" Background="#FFFEFC" AutomationProperties.Name="채팅 닫기"/>
                <Button x:Name="ExpandChat" DockPanel.Dock="Right" Width="28" Height="26" Margin="0,0,5,0" Content="□" Padding="0" Background="#FFFEFC" ToolTip="창 최대화" AutomationProperties.Name="창 최대화"/>
                <ComboBox x:Name="ProviderChoice" DockPanel.Dock="Right" Style="{StaticResource InjikawaProvider}" Height="28" MinWidth="100" Margin="0,0,7,0" VerticalAlignment="Center" AutomationProperties.Name="답변 모드" ToolTip="인직카와 모드는 로그인된 ChatGPT 계정으로 답변해요. 할 일 등록은 PC에서 처리해요.">
                    <ComboBoxItem Content="Codex" Tag="Codex"/><ComboBoxItem Content="로컬 모드" Tag="Ollama"/>
                </ComboBox>
                <Button x:Name="OpenCodexThread" DockPanel.Dock="Right" FontSize="12" FontWeight="SemiBold" Padding="9,4" Margin="0,0,6,0" Height="28" VerticalAlignment="Center" Background="#FFFEFC" Foreground="#555760" IsEnabled="False" AutomationProperties.Name="인직카와 대화 열기" ToolTip="데스크톱 앱에서 인직카와 대화 기록을 열어요.">
                    <StackPanel Orientation="Horizontal">
                        <Path Data="M 0,2 L 0,8 L 6,8 L 6,5 M 3,0 L 8,0 L 8,5 M 8,0 L 3,5" Stroke="#555760" StrokeThickness="1.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock Text="대화 열기"/>
                    </StackPanel>
                </Button>
                <TextBlock x:Name="ChatTitle" Text="인직카와" FontSize="21" Foreground="#24252B" FontWeight="Bold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Cursor="SizeAll" ToolTip="끌어서 창 이동"/>
            </DockPanel>
            <TabControl x:Name="Tabs" Grid.Row="1" BorderThickness="0" Background="Transparent" Padding="0,7,0,0">
                <TabItem Header="대화" Padding="10,3">
                    <DockPanel LastChildFill="True">
                        <DockPanel DockPanel.Dock="Bottom" Margin="0,9,0,0">
                            <Button x:Name="Send" DockPanel.Dock="Right" Content="보내기" Margin="7,0,0,0" Padding="10,5" Background="#E9EDFF" Foreground="#46589E"/>
                            <TextBox x:Name="MessageInput" Tag="무엇을 도와줄까?" Padding="7,5" AcceptsReturn="True" TextWrapping="Wrap" MaxHeight="100" VerticalScrollBarVisibility="Auto" AutomationProperties.Name="메시지 입력"/>
                        </DockPanel>
                        <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="대화 기록">
                            <StackPanel x:Name="Messages"/>
                        </ScrollViewer>
                    </DockPanel>
                </TabItem>
                <TabItem x:Name="ScheduleTab" Header="일정" Padding="10,3">
                    <DockPanel x:Name="TaskWorkspace" LastChildFill="True">
                        <StackPanel DockPanel.Dock="Top">
                            <Border Padding="7" Margin="0,0,0,9" CornerRadius="6" BorderThickness="1" Background="#FAFAF9">
                                <Border.Style>
                                    <Style TargetType="Border">
                                        <Setter Property="BorderBrush" Value="#EFEFEB"/>
                                        <Style.Triggers><Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter Property="BorderBrush" Value="#C8D1F1"/></Trigger></Style.Triggers>
                                    </Style>
                                </Border.Style>
                                <StackPanel>
                                    <DockPanel>
                                        <Button x:Name="CancelReminderEdit" DockPanel.Dock="Right" Content="취소" Margin="5,0,0,0" Visibility="Collapsed"/>
                                        <Button x:Name="AddTask" DockPanel.Dock="Right" Content="추가" Margin="7,0,0,0" Padding="13,4" MinHeight="32" FontWeight="SemiBold" Background="#E9EDFF" Foreground="#46589E"/>
                                        <ToggleButton x:Name="ReminderToggle" Style="{StaticResource TaskReminderToggle}" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="3,0,0,0" ToolTip="알림 설정" AutomationProperties.Name="알림 설정">
                                            <StackPanel Orientation="Horizontal">
                                                <Path Data="M 0,8 L 1.5,6.2 L 1.5,3.3 C 1.5,0 7,0 7,3.3 L 7,6.2 L 8.5,8 Z M 3.3,10 C 3.8,11 4.7,11 5.2,10" Stroke="#555760" StrokeThickness="1.05" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" VerticalAlignment="Center" Margin="1,4"/>
                                            </StackPanel>
                                        </ToggleButton>
                                        <TextBox x:Name="TaskTitle" Tag="새 할 일" Padding="5,4" VerticalContentAlignment="Center" MaxLength="200" BorderThickness="0" Background="Transparent" AutomationProperties.Name="새 할 일"/>
                                    </DockPanel>
                                    <StackPanel x:Name="ReminderFields" Orientation="Horizontal" Margin="3,8,0,0">
                                        <StackPanel.Style>
                                            <Style TargetType="StackPanel">
                                                <Setter Property="Visibility" Value="Collapsed"/>
                                                <Style.Triggers><DataTrigger Binding="{Binding IsChecked, ElementName=ReminderToggle}" Value="True"><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>
                                            </Style>
                                        </StackPanel.Style>
                                        <DatePicker x:Name="TaskDate" Style="{StaticResource TaskDateField}" Language="ko-KR" Width="148" AutomationProperties.Name="알림 날짜"/>
                                        <TextBox x:Name="TaskTime" Width="66" MaxLength="5" Padding="7,5" Margin="7,0,0,0" Tag="09:30" ToolTip="24시간 형식. 예: 09:30" AutomationProperties.Name="알림 시간"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>
                            <Border x:Name="TaskNotice" Background="#FFF7E8" CornerRadius="9" Padding="9,6" Margin="0,0,0,7">
                                <Border.Style>
                                    <Style TargetType="Border">
                                        <Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=TaskStatus}" Value=""><Setter Property="Visibility" Value="Collapsed"/></DataTrigger></Style.Triggers>
                                    </Style>
                                </Border.Style>
                                <TextBlock x:Name="TaskStatus" Foreground="#88613D" TextWrapping="Wrap"/>
                            </Border>
                            <DockPanel Margin="3,2,0,7" LastChildFill="True">
                                <ToggleButton x:Name="ImportantOnly" DockPanel.Dock="Right" Style="{StaticResource TaskReminderToggle}" Content="★ 중요만 보기" AutomationProperties.Name="중요한 할 일만 보기"/>
                                <TextBlock x:Name="TaskCounts" FontSize="12" Foreground="#666872" VerticalAlignment="Center"/>
                            </DockPanel>
                        </StackPanel>
                        <Grid>
                            <ScrollViewer x:Name="TaskScroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="할 일 목록">
                                <StackPanel x:Name="TaskItems" Margin="0,0,2,0"/>
                            </ScrollViewer>
                            <StackPanel x:Name="TaskEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,0,0,8" IsHitTestVisible="False">
                                <Border Width="40" Height="40" CornerRadius="14" Background="#F1F3FD" HorizontalAlignment="Center">
                                    <Path Data="M 0,6 L 5,11 L 14,0" Stroke="#A7A8AD" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                </Border>
                                <TextBlock x:Name="TaskEmptyText" Text="아직 할 일이 없어" Foreground="#666872" Margin="0,8,0,0"/>
                            </StackPanel>
                        </Grid>
                    </DockPanel>
                </TabItem>
                <TabItem Header="설정" Padding="10,3">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <StackPanel Margin="2,9,2,0">
                        <TextBlock Text="캐릭터 이름" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <DockPanel Margin="0,0,0,7">
                            <Button x:Name="SaveCharacterName" DockPanel.Dock="Right" Content="저장" Margin="7,0,0,0"/>
                            <TextBox x:Name="CharacterName" Padding="7,5" MaxLength="24" AutomationProperties.Name="캐릭터 이름"/>
                        </DockPanel>
                        <WrapPanel Margin="0,0,0,6">
                            <Button x:Name="ChooseCharacterImage" Content="이미지 바꾸기" Margin="0,0,6,6"/>
                            <Button x:Name="ResetCharacter" Content="기본 캐릭터" Margin="0,0,0,6"/>
                        </WrapPanel>
                        <TextBlock x:Name="CharacterStatus" Foreground="#666872" TextWrapping="Wrap" Margin="0,0,0,10"/>
                        <Border x:Name="FocusSettings" Background="White" CornerRadius="8" Padding="11" Margin="0,0,0,14">
                            <StackPanel>
                                <DockPanel Margin="0,0,0,8">
                                    <Button x:Name="ApplyFocusTimes" DockPanel.Dock="Right" Content="저장" Background="#E9EDFF" Foreground="#46589E" FontSize="12" Padding="9,4"/>
                                    <TextBlock Text="뽀모도로 시간 (분)" Foreground="#303138" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                </DockPanel>
                                <UniformGrid Columns="3" TextBlock.FontSize="12">
                                    <StackPanel Margin="0,0,6,0"><TextBlock Text="집중"/><TextBox x:Name="FocusMinutes" MaxLength="2" Padding="5,3" Margin="0,4,0,0" AutomationProperties.Name="집중 시간(분)"/></StackPanel>
                                    <StackPanel Margin="0,0,6,0"><TextBlock Text="짧은 휴식"/><TextBox x:Name="ShortMinutes" MaxLength="2" Padding="5,3" Margin="0,4,0,0" AutomationProperties.Name="짧은 휴식(분)"/></StackPanel>
                                    <StackPanel><TextBlock Text="긴 휴식"/><TextBox x:Name="LongMinutes" MaxLength="2" Padding="5,3" Margin="0,4,0,0" AutomationProperties.Name="긴 휴식(분)"/></StackPanel>
                                </UniformGrid>
                                <TextBlock x:Name="FocusFeedback" FontSize="12" Foreground="#666872" TextWrapping="Wrap" Margin="0,7,0,0" Text="집중 4회를 마치면 긴 휴식으로 넘어가요."/>
                            </StackPanel>
                        </Border>
                        <TextBlock Text="글자 크기" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <ComboBox Style="{StaticResource InjikawaProvider}" Height="32" x:Name="FontChoice" Width="150" HorizontalAlignment="Left" AutomationProperties.Name="글자 크기" Margin="0,0,0,15">
                            <ComboBoxItem Content="작게" Tag="12"/><ComboBoxItem Content="보통" Tag="14"/><ComboBoxItem Content="크게" Tag="16"/><ComboBoxItem Content="아주 크게" Tag="18"/>
                        </ComboBox>
                        <TextBlock Text="캐릭터 크기" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <ComboBox Style="{StaticResource InjikawaProvider}" Height="32" x:Name="PetChoice" Width="150" HorizontalAlignment="Left" AutomationProperties.Name="캐릭터 크기" Margin="0,0,0,15">
                            <ComboBoxItem Content="작게" Tag="100"/><ComboBoxItem Content="보통" Tag="144"/><ComboBoxItem Content="크게" Tag="180"/><ComboBoxItem Content="아주 크게" Tag="220"/>
                        </ComboBox>
                        <TextBlock Text="창 크기" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <ComboBox Style="{StaticResource InjikawaProvider}" Height="32" x:Name="WindowChoice" Width="150" HorizontalAlignment="Left" AutomationProperties.Name="창 크기" Margin="0,0,0,15">
                            <ComboBoxItem Content="작게" Tag="344,353"/><ComboBoxItem Content="보통" Tag="384,388"/><ComboBoxItem Content="크게" Tag="466,480"/><ComboBoxItem Content="직접 조절"/>
                        </ComboBox>
                        <TextBlock x:Name="ShortcutStatus" Foreground="#666872" TextWrapping="Wrap"/>
                    </StackPanel>
                    </ScrollViewer>
                </TabItem>
            </TabControl>
        </Grid>
    </Border>
    <Thumb x:Name="ResizeTopLeft" Width="16" Height="16" Margin="4" HorizontalAlignment="Left" VerticalAlignment="Top" Cursor="SizeNWSE" ToolTip="끌어서 크기 조절" AutomationProperties.Name="왼쪽 위 크기 조절">
        <Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="Transparent"><Path Data="M 3,13 L 13,3 M 3,8 L 8,3" Stroke="#73747B" StrokeThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Thumb.Template>
    </Thumb>
    <Thumb x:Name="ResizeBottomRight" Width="18" Height="18" Margin="4" HorizontalAlignment="Right" VerticalAlignment="Bottom" Cursor="SizeNWSE" ToolTip="끌어서 크기 조절" AutomationProperties.Name="오른쪽 아래 크기 조절">
        <Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="Transparent"><Path Data="M 3,13 L 13,3 M 8,13 L 13,8" Stroke="#73747B" StrokeThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Thumb.Template>
    </Thumb>
    </Grid>
</Window>
'@

$image = $pet.FindName('PetImage')
$defaultCharacterImage = [Windows.Markup.XamlReader]::Parse(@'
<DrawingImage xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
    <DrawingImage.Drawing>
        <DrawingGroup>
            <GeometryDrawing Brush="#798BD0" Geometry="M 24,7 H 76 A 17,17 0 0 1 93,24 V 64 A 17,17 0 0 1 76,81 H 47 L 25,96 V 81 H 24 A 17,17 0 0 1 7,64 V 24 A 17,17 0 0 1 24,7 Z"/>
            <GeometryDrawing Brush="White" Geometry="M 24,45 L 30,39 L 43,52 L 70,25 L 76,31 L 43,64 Z"/>
        </DrawingGroup>
    </DrawingImage.Drawing>
</DrawingImage>
'@)
$messages = $chat.FindName('Messages')
$scroll = $chat.FindName('Scroll')
$messageInput = $chat.FindName('MessageInput')
$send = $chat.FindName('Send')
$providerChoice = $chat.FindName('ProviderChoice')
$openCodexThread = $chat.FindName('OpenCodexThread')
$tabs = $chat.FindName('Tabs')
$scheduleTab = $chat.FindName('ScheduleTab')
$tabs.SelectedItem = $scheduleTab
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(100)

function Add-Bubble([string]$Text, [bool]$IsUser = $false, [string]$Source = '') {
    $label = [Windows.Controls.TextBox]::new()
    $label.Text = $Text
    $label.TextWrapping = 'Wrap'
    $label.IsReadOnly = $true
    $label.AcceptsReturn = $true
    $label.BorderThickness = [Windows.Thickness]::new(0)
    $label.Padding = [Windows.Thickness]::new(0)
    $label.Background = [Windows.Media.Brushes]::Transparent
    $label.ToolTip = '드래그해서 선택 · Ctrl+C로 복사'
    $copyMenu = [Windows.Controls.ContextMenu]::new()
    $copyItem = [Windows.Controls.MenuItem]::new()
    $copyItem.Header = '복사'
    $copyItem.Tag = $label
    $copyItem.Add_Click({
        param($item, $event)
        $text = if ($item.Tag.SelectedText) { $item.Tag.SelectedText } else { $item.Tag.Text }
        try { [Windows.Clipboard]::SetText($text) } catch { }
    })
    [void]$copyMenu.Items.Add($copyItem)
    $label.ContextMenu = $copyMenu
    $bubble = [Windows.Controls.Border]::new()
    $bubble.CornerRadius = [Windows.CornerRadius]::new(9)
    $bubble.Padding = [Windows.Thickness]::new(9, 6, 9, 6)
    $bubble.Margin = [Windows.Thickness]::new(0, 0, 3, 6)
    $bubble.MaxWidth = 284
    $bubble.Child = $label
    if ($IsUser) {
        $bubble.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#E7EBFC')
        $bubble.HorizontalAlignment = 'Right'
    } else {
        $bubble.Background = [Windows.Media.Brushes]::White
        $bubble.HorizontalAlignment = 'Left'
    }
    if ($Source) {
        $caption = [Windows.Controls.TextBlock]::new()
        $caption.Text = if ($Source -eq '인직카와') { $script:characterName } else { $Source }
        if ($Source -eq '인직카와') { $caption.Tag = 'CharacterCaption' }
        $caption.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#505C99')
        $caption.FontSize = 11
        $caption.FontWeight = 'SemiBold'
        $caption.Margin = [Windows.Thickness]::new(0, 0, 0, 3)
        $bubble.Child = $null
        $group = [Windows.Controls.StackPanel]::new()
        [void]$group.Children.Add($caption)
        [void]$group.Children.Add($label)
        $bubble.Child = $group
    }
    [void]$messages.Children.Add($bubble)
    if ($messages.Children.Count -gt 40) { $messages.Children.RemoveAt(1) }
    $scroll.ScrollToEnd()
}

function Show-Chat([bool]$Activate = $true) {
    if (-not $chat.IsVisible) { Set-ChatPlacement }
    if (-not $chat.IsVisible) { $chat.ShowActivated = $Activate; $chat.Show() }
    if ($Activate) {
        [void]$chat.Activate()
        if ($tabs.SelectedIndex -eq 0) { [void]$messageInput.Focus() }
    }
}

function Submit-LocalChat {
    $content = [Net.Http.StringContent]::new($script:pendingBody, [Text.Encoding]::UTF8, 'application/json')
    $script:request = $http.PostAsync($script:localEndpoint, $content)
    $script:requestContent = $content
}

function Set-ChatBusy([string]$Provider) {
    $ready = -not $Provider
    $send.IsEnabled = $ready
    $send.Content = switch ($Provider) { 'Ollama' { '로컬 응답 중' }; 'Codex' { '답변 중' }; default { '보내기' } }
    if ($ready -and $chat.IsVisible -and $tabs.SelectedIndex -eq 0) { [void]$messageInput.Focus() }
}

function Send-Message([string]$Source = '') {
    $text = $messageInput.Text.Trim()
    if (-not $text -or $script:request -or $script:codexProcess) { return }
    try { Start-LocalModel } catch { Add-Bubble 'Ollama를 시작하지 못했어. Windows에 Ollama가 설치되어 있는지 확인해 줘.'; return }
    $turn = @{ role = 'user'; content = $text }
    $script:pendingIsTask = $script:waitingForTaskDetail -or (Test-TaskRequest $text)
    $instructions = Get-CharacterInstructions
    if ($script:pendingIsTask) { $instructions += "`n" + (Get-TaskInstructions) }
    $payload = @{
        model = $script:modelName
        stream = $false
        think = $false
        messages = @(@{ role = 'system'; content = $instructions }) + @($script:history.ToArray()) + @($turn)
        options = @{ num_predict = $(if ($script:pendingIsTask) { 650 } else { 280 }); num_ctx = 4096 }
    }
    if ($script:pendingIsTask) { $payload.format = $taskReplySchema }
    $script:pendingBody = $payload | ConvertTo-Json -Compress -Depth 10
    $script:localMessageSource = $Source
    Add-Bubble $text $true $Source
    $messageInput.Clear()
    Set-ChatBusy 'Ollama'
    $script:pendingTurn = $turn
    $script:connectDeadline = [DateTime]::UtcNow.AddSeconds(8)
    Submit-LocalChat
    $timer.Start()
}

$timer.Add_Tick({
    if (-not $script:request -or -not $script:request.IsCompleted) { return }
    $script:requestContent.Dispose()
    if ($script:request.IsFaulted -and -not $script:localServer.HasExited -and [DateTime]::UtcNow -lt $script:connectDeadline) {
        Submit-LocalChat
        return
    }
    $timer.Stop()
    try {
        $response = $script:request.GetAwaiter().GetResult()
        try {
            if (-not $response.IsSuccessStatusCode) {
                $status = [int]$response.StatusCode
                if ($status -eq 404) { Add-Bubble 'Ollama에서 qwen3:4b 모델을 찾지 못했어.' $false $script:localMessageSource }
                else { Add-Bubble "로컬 모델이 응답하지 못했어 ($status). 다시 보내 줘." $false $script:localMessageSource }
                return
            }
            $json = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
            $answer = $json.message.content
            if ([string]::IsNullOrWhiteSpace($answer)) { Add-Bubble '이번엔 답이 안 왔어. 다시 한 번 물어봐 줘.' $false $script:localMessageSource; return }
            if ($script:pendingIsTask) { $answer = Resolve-TaskReply $answer }
            Add-ChatHistory $script:pendingTurn.content $answer
            Add-Bubble $answer $false $script:localMessageSource
        } finally { $response.Dispose() }
    } catch {
        Add-Bubble 'PC에서 실행하는 Ollama가 연결되지 않았어. 잠깐 뒤에 다시 보내 줘.' $false $script:localMessageSource
    } finally {
        $script:request = $null
        $script:pendingTurn = $null
        $script:pendingBody = $null
        $script:localMessageSource = ''
        Set-ChatBusy ''
    }
})

function Send-SelectedMessage([switch]$Ephemeral) {
    $text = $messageInput.Text.Trim()
    if (-not $text -or $script:request -or $script:codexProcess) { return }
    $quickReply = if ($text -match '^(?:ㅎ\s*ㅇ(?:\s*ㅎ\s*ㅇ)?|안녕(?:하세요)?|안뇽|하이|헬로|hi|hello)[\s!?.,~～ㅋㅎ]*$') {
        $greeting
    } elseif ($text -match '^(?:ㅇ\s*ㅎ|ㅇ\s*ㅇ|ㅇ\s*ㅋ|오케이|알겠어)[\s!.,~～ㅋㅎ]*$') {
        '어, 오케이고~'
    }
    if ($quickReply) {
        $messageInput.Clear()
        Add-Bubble $text $true '나'
        Add-Bubble $quickReply $false '인직카와'
        if (-not $Ephemeral) { Add-ChatHistory $text $quickReply }
        if ($providerChoice.SelectedItem.Tag -ne 'Ollama' -and -not $Ephemeral) {
            try { Save-CodexExchange $text $quickReply }
            catch { Add-Bubble '이번 답변은 표시했지만 위젯의 대화 기록에 저장하지 못했어.' $false '인직카와' }
        }
        return
    }
    $numberedTasks = @(Get-RecentNumberedTasks $text)
    if ($numberedTasks.Count) {
        $messageInput.Clear()
        Add-Bubble $text $true '나'
        $result = ConvertTo-Json -InputObject @{ action = 'add'; tasks = $numberedTasks } -Depth 4 -Compress
        $answer = Resolve-TaskReply $result
        Add-ChatHistory $text $answer
        Add-Bubble $answer $false '할 일'
        return
    }
    if ($providerChoice.SelectedItem.Tag -eq 'Ollama') { Send-Message; return }
    if ($script:waitingForTaskDetail -or (Test-TaskRequest $text)) { Send-Message '로컬 할 일'; return }
    Send-CodexMessage -Ephemeral:$Ephemeral
}

$send.Add_Click({ Send-SelectedMessage })
$messageInput.Add_PreviewKeyDown({
    param($sender, $event)
    if ($event.Key -ne 'Enter' -or ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Shift)) { return }
    $event.Handled = $true
    Send-SelectedMessage
})
$chat.FindName('CloseChat').Add_Click({ $chat.Hide() })
. (Join-Path $PSScriptRoot 'Tasks.ps1')
. (Join-Path $PSScriptRoot 'ChatTasks.ps1')
. (Join-Path $PSScriptRoot 'WindowsControls.ps1')
. (Join-Path $PSScriptRoot 'CodexBridge.ps1')
. (Join-Path $PSScriptRoot 'Schedule.ps1')
. (Join-Path $PSScriptRoot 'GoogleCalendar.ps1')
. (Join-Path $PSScriptRoot 'Pomodoro.ps1')
$openCodexThread.Add_Click({ Open-CodexConversation })
$chat.Add_PreviewKeyDown({ param($sender, $event) if ($event.Key -eq 'Escape') { $event.Handled = $true; $chat.Hide() } })
$chat.Add_Closing({ param($sender, $event) if (-not $script:closing) { $event.Cancel = $true; $chat.Hide() } })

$image.Add_MouseLeftButtonDown({ param($sender, $event) $script:press = $event.GetPosition($pet); [void]$image.CaptureMouse() })
$image.Add_MouseMove({
    param($sender, $event)
    if ($null -eq $script:press -or $event.LeftButton -ne 'Pressed') { return }
    $point = $event.GetPosition($pet)
    if ([Math]::Abs($point.X - $script:press.X) -lt 4 -and [Math]::Abs($point.Y - $script:press.Y) -lt 4) { return }
    $script:press = $null
    $image.ReleaseMouseCapture()
    $chat.Hide()
    try { $pet.DragMove() } catch [InvalidOperationException] { }
})
$image.Add_MouseLeftButtonUp({
    if ($null -eq $script:press) { return }
    $script:press = $null
    $image.ReleaseMouseCapture()
    if ($chat.IsVisible) { $chat.Hide() } else { Show-Chat }
})

$menu = [Windows.Controls.ContextMenu]::new()
$openItem = [Windows.Controls.MenuItem]::new()
$openItem.Header = '대화 열기'
$openItem.Add_Click({ $tabs.SelectedIndex = 0; Show-Chat })
[void]$menu.Items.Add($openItem)
$scheduleItem = [Windows.Controls.MenuItem]::new()
$scheduleItem.Header = '일정 열기'
$scheduleItem.Add_Click({ $tabs.SelectedItem = $scheduleTab; Show-Chat })
[void]$menu.Items.Add($scheduleItem)
$hideItem = [Windows.Controls.MenuItem]::new()
$hideItem.Header = '숨기기'
$hideItem.Add_Click({ if ($script:registered) { Toggle-Companion } else { $chat.FindName('ShortcutStatus').Text = '단축키를 등록하지 못했어.'; $tabs.SelectedIndex = 2; Show-Chat } })
[void]$menu.Items.Add($hideItem)
$quitItem = [Windows.Controls.MenuItem]::new()
$quitItem.Header = '종료'
$quitItem.Add_Click({ $pet.Close() })
[void]$menu.Items.Add($quitItem)
$image.ContextMenu = $menu

$pet.Add_Closed({
    $script:closing = $true
    $timer.Stop()
    $codexTimer.Stop()
    $taskTimer.Stop()
    $showTimer.Stop()
    $http.Dispose()
    Stop-LocalModel
    Stop-CodexReply
    $chat.Close()
})

$float = [Windows.Media.Animation.DoubleAnimation]::new(0, -3, [Windows.Duration]::new([TimeSpan]::FromSeconds(1.3)))
$float.AutoReverse = $true
$float.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
$image.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $float)
$area = [Windows.SystemParameters]::WorkArea
$pet.Left = $area.Right - $pet.Width - 27
if ($OpenOnStart) { $pet.Left = [Math]::Max($area.Left, $pet.Left - 180) }
$pet.Top = $area.Bottom - $pet.Height - 14
Add-Bubble $greeting
Show-SavedCodexMessages
$app = [Windows.Application]::new()
$app.Add_DispatcherUnhandledException({
    param($sender, $event)
    $entry = '{0:o} {1}' -f [DateTimeOffset]::Now, $event.Exception.GetType().FullName
    try { [IO.File]::AppendAllText((Join-Path $PSScriptRoot 'Errors.log'), $entry + [Environment]::NewLine) } catch { }
    $event.Handled = $true
})
$showTimer = [Windows.Threading.DispatcherTimer]::new()
$showTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$showTimer.Add_Tick({
    if ($showSignal.WaitOne(0)) {
        if (-not $pet.IsVisible) { $pet.Show() }
        Show-Chat
    }
})
$pet.Add_ContentRendered({
    $taskTimer.Start()
    $showTimer.Start()
    if ($OpenSchedule -or $OpenTasks) { $tabs.SelectedItem = $scheduleTab }
    if ($OpenOnStart -or $OpenTasks -or $OpenSchedule) { Show-Chat }
    Check-TaskReminders
    if ($env:INJIKAWA_START_READY) {
        try {
            $ready = [Threading.EventWaitHandle]::OpenExisting($env:INJIKAWA_START_READY)
            try { [void]$ready.Set() } finally { $ready.Dispose() }
        } catch [Threading.WaitHandleCannotBeOpenedException] { }
    }
})
try {
    if ($VerifyStartup) { return }
    Start-CharacterTray
    [void]$app.Run($pet)
} finally { Stop-CharacterTray; $instance.ReleaseMutex(); $instance.Dispose(); $showSignal.Dispose() }

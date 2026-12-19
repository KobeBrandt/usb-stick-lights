# The desktop window. $App holds its state, $Ui its named controls.
$TickMs = 15
$FlickerMs = 60
$BlipMs = 120
$HitMs = 150
$RepeatBlipMs = 200
$ThemeCheckMs = 2000
$MaxSteps = 32
$ThemeKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$Themes = @{
    Dark  = @{ Back = '#17181B'; Raised = '#24262B'; Line = '#3A3D45'; Ink = '#F1F1EF'; Muted = '#A3A6AE'
               Accent = '#F2B441'; OnAccent = '#231800'; Tint = '#3A3020'; Metal = '#8D929C'; Lamp = '#FFC355' }
    Light = @{ Back = '#F6F6F4'; Raised = '#FFFFFF'; Line = '#CFD0D4'; Ink = '#1C1D20'; Muted = '#5C5F67'
               Accent = '#8F5600'; OnAccent = '#FFFFFF'; Tint = '#FBEBCB'; Metal = '#9DA2AC'; Lamp = '#FFB020' }
}
$ModeHints = @{
    Step  = 'Every beat moves the selected effect one step. Pick an effect on the left, also while playing.'
    Bands = 'From left to right: bass, low mids, high mids, treble.'
    Pulse = 'All four sticks react together on every beat.'
    Level = 'The louder the sound, the more sticks react, from left to right.'
}

function New-AppState {
    @{
        Lights = [ordered]@{}; Order = @(); Show = $null; Clock = [Diagnostics.Stopwatch]::StartNew()
        Manual = @($false) * $StickCount; WasOn = @($false) * $StickCount
        Marks = @($null) * $StickCount; DarkUntil = @(0.0) * $StickCount
        Frames = @('0000') * 8; Player = New-SoundPlayer
        SoundPath = ''; Analysis = $null; Analyzing = $null; Ordering = $null; Theme = ''; NextThemeCheck = 0; Syncing = $false
    }
}

# WPF's own player needs Windows Media Player, which is not always installed, so this uses the Windows runtime one.
function New-SoundPlayer {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    [void][Windows.Media.Playback.MediaPlayer, Windows.Media, ContentType = WindowsRuntime]
    [void][Windows.Media.Core.MediaSource, Windows.Media, ContentType = WindowsRuntime]
    New-Object Windows.Media.Playback.MediaPlayer
}

function Set-Status([string]$Text) { $Ui.Status.Text = $Text }

# --- Theme ---------------------------------------------------------------

function Get-WindowsTheme {
    $setting = Get-ItemProperty $ThemeKey -Name AppsUseLightTheme -ErrorAction SilentlyContinue
    if ($setting -and $setting.AppsUseLightTheme -eq 0) { 'Dark' } else { 'Light' }
}

function Set-Theme([string]$Name) {
    if ($App.Theme -eq $Name) { return }
    $App.Theme = $Name
    foreach ($entry in $Themes[$Name].GetEnumerator()) {
        $Ui.Window.Resources[$entry.Key] = [Windows.Media.BrushConverter]::new().ConvertFromString($entry.Value)
    }
    $handle = (New-Object Windows.Interop.WindowInteropHelper $Ui.Window).Handle
    if ($handle -ne [IntPtr]::Zero) { [TitleBar]::SetDark($handle, $Name -eq 'Dark') }
}

# --- Sticks --------------------------------------------------------------

function Disconnect-Sticks {
    Stop-Show
    Close-Lights $App.Lights
    $App.Lights = [ordered]@{}
    $App.Order = @()
}

function Connect-Sticks {
    Disconnect-Sticks
    try {
        $letters = @(Get-StickLetters)
        $App.Lights = Open-Lights $letters
        $saved = Read-Order $letters
        $App.Order = if ($saved) { $saved } else { $letters }
        if ($saved) {
            Set-Status 'Sticks connected.'
        } else {
            $Ui.SetupTab.IsSelected = $true
            Set-Status 'Set the stick order first, so effects run from left to right.'
        }
    } catch {
        Set-Status "$($_.Exception.Message) The preview works without them. Plug them in and use Reconnect sticks on the Setup tab."
    }
    Reset-Setup
}

# A blip is given when a stick becomes active, and again whenever its mark changes.
function Set-StickActivity([int]$Index, [bool]$On, $Mark) {
    $light = if ($App.Order.Count) { $App.Lights[$App.Order[$Index]] }
    if ($light) { Assert-LightWorks $light $App.Order[$Index] }
    $now = $App.Clock.Elapsed.TotalMilliseconds
    if ($Ui.StyleFlicker.IsChecked) {
        if ($light -and $On -ne $App.WasOn[$Index]) { $light.Set($On) }
        $dark = $On -and ([Math]::Floor($now / $FlickerMs) % 2)
    } else {
        if ($On -and (-not $App.WasOn[$Index] -or $Mark -ne $App.Marks[$Index])) {
            if ($light) { $light.Blip() }
            $App.DarkUntil[$Index] = $now + $BlipMs
        }
        $dark = $now -lt $App.DarkUntil[$Index]
    }
    $App.WasOn[$Index] = $On
    $App.Marks[$Index] = $Mark
    $Ui.Sticks[$Index].Tag = if ($dark) { 0.0 } else { 1.0 }
}

function Reset-Activity {
    foreach ($light in $App.Lights.Values) { $light.Set($false) }
    for ($i = 0; $i -lt $StickCount; $i++) {
        $App.WasOn[$i] = $false
        $App.Marks[$i] = $null
        $App.DarkUntil[$i] = 0.0
    }
}

# --- Shows ---------------------------------------------------------------

function Stop-Show {
    $App.Show = $null
    $App.Ordering = $null
    $App.Player.Pause()
    $Ui.PlaySound.Content = 'Play sound'
    Reset-Activity
    Reset-Setup
}

function Start-Effect($Effect) {
    Stop-Show
    $App.Show = @{ Kind = 'Effect'; Effect = $Effect; Step = -1; Next = $App.Clock.Elapsed.TotalMilliseconds; Frame = '0000' }
    Set-Status "Playing $($Effect.Name)."
}

function Start-Sound {
    Stop-Show
    $App.Show = @{ Kind = 'Sound'; Step = -1; Frame = '0000' }
    $App.Player.PlaybackSession.Position = [TimeSpan]::Zero
    $App.Player.Play()
    $Ui.PlaySound.Content = 'Stop sound'
    Set-Status 'Playing sound.'
}

function Test-SoundPlaying { $App.Show -and $App.Show.Kind -eq 'Sound' }

function Get-EffectState($Show) {
    $now = $App.Clock.Elapsed.TotalMilliseconds
    if ($now -ge $Show.Next) {
        $Show.Step++
        $Show.Next = [Math]::Max($Show.Next + 1000 / $Ui.Speed.Value * $Show.Effect.Pace, $now)
        $Show.Frame = Get-Frame $Show.Effect $Show.Step
    }
    @{ Frame = $Show.Frame; Marks = @($Show.Step) * $StickCount }
}

function Get-SoundMode {
    foreach ($mode in 'Bands', 'Pulse', 'Level') { if ($Ui["Mode$mode"].IsChecked) { return $mode } }
    'Step'
}

function Test-RecentHit([double[]]$Times, [int]$Count, [double]$Time) {
    $Count -gt 0 -and ($Time - $Times[$Count - 1]) * 1000 -lt $HitMs
}

function Get-BandState([double]$Time) {
    $hits = $App.Analysis.BandHits
    $marks = @($hits | ForEach-Object { [AudioAnalysis]::CountUntil($_, $Time) })
    $frame = -join (0..($StickCount - 1) | ForEach-Object { [int](Test-RecentHit $hits[$_] $marks[$_] $Time) })
    @{ Frame = $frame; Marks = $marks }
}

function Get-LevelState([double]$Time) {
    $active = [int][Math]::Min([Math]::Floor($App.Analysis.LevelAt($Time) * ($StickCount + 1)), $StickCount)
    @{ Frame = ('1' * $active).PadRight($StickCount, '0'); Marks = @([Math]::Floor($Time * 1000 / $RepeatBlipMs)) * $StickCount }
}

function Get-SoundState($Show, [double]$Time) {
    $mode = Get-SoundMode
    if ($mode -eq 'Bands') { return Get-BandState $Time }
    if ($mode -eq 'Level') { return Get-LevelState $Time }
    $beats = $App.Analysis.Beats
    $beat = [AudioAnalysis]::CountUntil($beats, $Time)
    if ($mode -eq 'Pulse') {
        $frame = ([string][int](Test-RecentHit $beats $beat $Time)) * $StickCount
    } else {
        if ($beat -ne $Show.Step -and $beat) { $Show.Frame = Get-Frame $Ui.EffectList.SelectedItem.Tag ($beat - 1) }
        $Show.Step = $beat
        $frame = $Show.Frame
    }
    @{ Frame = $frame; Marks = @($beat) * $StickCount }
}

function Update-SoundProgress([double]$Time) {
    $total = $App.Analysis.Duration
    $Ui.SoundProgress.Value = [Math]::Min($Time / $total, 1)
    $Ui.SoundTime.Text = '{0:m\:ss} / {1:m\:ss}' -f [TimeSpan]::FromSeconds($Time), [TimeSpan]::FromSeconds($total)
}

function Get-OrderingState {
    $letter = $App.Ordering.Letters[$App.Ordering.Assigned.Count]
    $frame = -join ($App.Order | ForEach-Object { [int]($_ -eq $letter) })
    @{ Frame = $frame; Marks = @([Math]::Floor($App.Clock.ElapsedMilliseconds / ($RepeatBlipMs * 2))) * $StickCount }
}

function Get-IdleState { @{ Frame = '0' * $StickCount; Marks = @(0) * $StickCount } }

# The player pauses itself at the end of the file.
function Test-SoundEnded {
    $session = $App.Player.PlaybackSession
    "$($session.PlaybackState)" -eq 'Paused' -and $session.Position.TotalMilliseconds -gt 0 -and $session.Position -ge $session.NaturalDuration
}

function Get-ShowState {
    if ($App.Ordering) { return Get-OrderingState }
    if (-not $App.Show) { return Get-IdleState }
    if ($App.Show.Kind -eq 'Effect') { return Get-EffectState $App.Show }
    $time = $App.Player.PlaybackSession.Position.TotalSeconds
    Update-SoundProgress $time
    if (Test-SoundEnded) {
        Stop-Show
        Set-Status 'The sound has finished.'
        return Get-IdleState
    }
    Get-SoundState $App.Show $time
}

function Update-App {
    try {
        Complete-Analysis
        $state = Get-ShowState
        for ($i = 0; $i -lt $StickCount; $i++) {
            $mark = "$($state.Marks[$i])/$($App.Manual[$i])"
            Set-StickActivity $i ($state.Frame[$i] -eq '1' -or $App.Manual[$i]) $mark
        }
        if ($App.Clock.ElapsedMilliseconds -ge $App.NextThemeCheck) {
            $App.NextThemeCheck = $App.Clock.ElapsedMilliseconds + $ThemeCheckMs
            Set-Theme (Get-WindowsTheme)
        }
    } catch {
        $message = $_.Exception.Message
        Disconnect-Sticks
        Reset-Setup
        Set-Status "$message Use Reconnect sticks on the Setup tab."
    }
}

# --- Sound file ----------------------------------------------------------

function Open-Sound([string]$Path) {
    Stop-Show
    $App.Analysis = $null
    $Ui.PlaySound.IsEnabled = $false
    $Ui.SoundName.Text = [IO.Path]::GetFileName($Path)
    $Ui.SoundInfo.Text = 'Finding the beats...'
    $App.SoundPath = $Path
    $App.Analyzing = [AudioAnalysis]::AnalyzeAsync($Path)
}

function Select-Sound {
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = 'Sound files|*.mp3;*.wav;*.m4a;*.aac;*.wma;*.flac|All files|*.*'
    if ($dialog.ShowDialog($Ui.Window)) { Open-Sound $dialog.FileName }
}

function Complete-Analysis {
    $task = $App.Analyzing
    if (-not $task -or -not $task.IsCompleted) { return }
    $App.Analyzing = $null
    if ($task.IsFaulted) {
        $Ui.SoundInfo.Text = 'Windows could not read this file. Try an MP3 or WAV file.'
        Set-Status $task.Exception.GetBaseException().Message
        return
    }
    $App.Analysis = $task.Result
    $App.Player.Source = [Windows.Media.Core.MediaSource]::CreateFromUri([Uri]$App.SoundPath)
    $count = $App.Analysis.Beats.Count
    $Ui.SoundInfo.Text = if ($count) { "About $([Math]::Round($App.Analysis.Bpm)) BPM, $count beats" } else { 'No beats found. Try the loudness meter.' }
    $Ui.PlaySound.IsEnabled = $true
    Update-SoundProgress 0
}

# --- Effect list and pattern editor --------------------------------------

function Update-EffectList([string]$Selected) {
    $App.Syncing = $true
    $Ui.EffectList.Items.Clear()
    foreach ($effect in @($Effects) + @(Read-Patterns)) {
        $item = New-Object Windows.Controls.ListBoxItem
        $item.Content = $effect.Name
        $item.Tag = $effect
        [void]$Ui.EffectList.Items.Add($item)
        if ($effect.Name -eq $Selected) { $Ui.EffectList.SelectedItem = $item }
    }
    if (-not $Ui.EffectList.SelectedItem) { $Ui.EffectList.SelectedIndex = 0 }
    $App.Syncing = $false
}

function Update-Cells {
    $Ui.Cells.Children.Clear()
    $Ui.Cells.Columns = $App.Frames.Count
    for ($row = 0; $row -lt $StickCount; $row++) {
        for ($step = 0; $step -lt $App.Frames.Count; $step++) { Add-Cell $row $step }
    }
    $Ui.RemoveStep.IsEnabled = $App.Frames.Count -gt 1
    $Ui.AddStep.IsEnabled = $App.Frames.Count -lt $MaxSteps
}

function Add-Cell([int]$Row, [int]$Step) {
    $cell = New-Object Windows.Controls.Primitives.ToggleButton
    $cell.Style = $Ui.Window.FindResource('Cell')
    $cell.IsChecked = $App.Frames[$Step][$Row] -eq '1'
    $cell.Tag = @{ Row = $Row; Step = $Step }
    [Windows.Automation.AutomationProperties]::SetName($cell, "Stick $($Row + 1), step $($Step + 1)")
    $cell.Add_Click({ Set-Cell $this.Tag.Step $this.Tag.Row $this.IsChecked })
    [void]$Ui.Cells.Children.Add($cell)
}

function Set-Cell([int]$Step, [int]$Row, [bool]$On) {
    $characters = $App.Frames[$Step].ToCharArray()
    $characters[$Row] = if ($On) { '1' } else { '0' }
    $App.Frames[$Step] = -join $characters
}

function Set-EditorFrames([string[]]$Frames) {
    $App.Frames = @($Frames)
    Update-Cells
}

function Copy-SelectedEffect {
    $effect = $Ui.EffectList.SelectedItem.Tag
    if (-not $effect.Frames) { Set-Status "$($effect.Name) is random, so it has no steps to load."; return }
    Set-EditorFrames $effect.Frames
    $Ui.PatternName.Text = if ($effect.Custom) { $effect.Name } else { "My $($effect.Name)" }
}

function Save-EditorPattern {
    $name = $Ui.PatternName.Text.Trim()
    try {
        Save-Pattern $name $App.Frames
        Update-EffectList $name
        Set-Status "Saved $name."
    } catch { Set-Status $_.Exception.Message }
}

function Remove-EditorPattern {
    $name = $Ui.PatternName.Text.Trim()
    if (@(Read-Patterns | ForEach-Object { $_.Name }) -notcontains $name) {
        Set-Status 'Enter the name of a saved pattern to delete it.'
        return
    }
    $answer = [Windows.MessageBox]::Show($Ui.Window, "Delete the pattern '$name'?", 'USB lights', 'OKCancel', 'Question')
    if ($answer -ne 'OK') { return }
    Remove-Pattern $name
    Update-EffectList
    Set-Status "Deleted $name."
}

# --- Setup ---------------------------------------------------------------

function Reset-Setup {
    $connected = $App.Order.Count -gt 0
    $Ui.StartOrder.IsEnabled = $connected
    $Ui.TestOrder.IsEnabled = $connected
    $Ui.Positions.Visibility = 'Collapsed'
    $order = ($App.Order | ForEach-Object { "${_}:" }) -join '  '
    $Ui.SetupText.Text = if ($connected) { "Order from left to right: $order" } else { 'The sticks are not connected.' }
}

function Start-Ordering {
    Stop-Show
    $App.Ordering = @{ Letters = @($App.Lights.Keys); Assigned = @{} }
    foreach ($button in $Ui.Positions.Children) { $button.IsEnabled = $true }
    $Ui.Positions.Visibility = 'Visible'
    $Ui.SetupText.Text = 'One of your sticks is flickering or blipping now. Which position is it, counted from the left?'
}

function Set-Position([int]$Position) {
    if (-not $App.Ordering) { return }
    $assigned = $App.Ordering.Assigned
    $assigned[$Position] = $App.Ordering.Letters[$assigned.Count]
    $Ui.Positions.Children[$Position].IsEnabled = $false
    if ($assigned.Count -lt $StickCount) { return }
    $App.Order = @(0..($StickCount - 1) | ForEach-Object { $assigned[$_] })
    Save-Order $App.Order
    Stop-Show
    Set-Status 'Stick order saved.'
}

# --- Window --------------------------------------------------------------

function New-Ui {
    [xml]$xaml = Get-Content (Join-Path $Library 'Window.xaml') -Raw -Encoding UTF8
    $window = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
    $controls = @{ Window = $window; Sticks = @() }
    foreach ($attribute in $xaml.SelectNodes('//@*[local-name()="Name"]')) {
        $control = $window.FindName($attribute.Value)
        if ($control) { $controls[$attribute.Value] = $control }
    }
    for ($i = 0; $i -lt $StickCount; $i++) {
        $stick = New-Object Windows.Controls.Button -Property @{ Content = "$($i + 1)"; Tag = 1.0; Style = $window.FindResource('Stick') }
        [void]$controls.Stage.Children.Add($stick)
        $controls.Sticks += $stick
        $position = New-Object Windows.Controls.Button -Property @{ Content = "Position $($i + 1)"; Tag = $i; Margin = '0,0,8,0' }
        [void]$controls.Positions.Children.Add($position)
    }
    $controls
}

# Returns the stick for keys 1 to 4, or -1. Keys typed in the name box are left alone.
function Get-KeyStick($KeyEvent) {
    if ($KeyEvent.OriginalSource -is [Windows.Controls.TextBox]) { return -1 }
    if ("$($KeyEvent.Key)" -match '^(D|NumPad)([1-4])$') { return [int]$Matches[2] - 1 }
    -1
}

function Register-ManualControl {
    foreach ($stick in $Ui.Sticks) {
        $stick.Add_PreviewMouseLeftButtonDown({ $App.Manual[[int]$this.Content - 1] = $true })
        $stick.Add_PreviewMouseLeftButtonUp({ $App.Manual[[int]$this.Content - 1] = $false })
        $stick.Add_MouseLeave({ $App.Manual[[int]$this.Content - 1] = $false })
    }
    $Ui.Window.Add_PreviewKeyDown({ $index = Get-KeyStick $_; if ($index -ge 0) { $App.Manual[$index] = $true; $_.Handled = $true } })
    $Ui.Window.Add_PreviewKeyUp({ $index = Get-KeyStick $_; if ($index -ge 0) { $App.Manual[$index] = $false } })
    $Ui.Window.Add_Deactivated({ for ($i = 0; $i -lt $StickCount; $i++) { $App.Manual[$i] = $false } })
}

function Register-ShowControls {
    $Ui.EffectList.Add_SelectionChanged({
        if ($App.Syncing -or (Test-SoundPlaying)) { return }
        Start-Effect $Ui.EffectList.SelectedItem.Tag
    })
    $Ui.PlayEffect.Add_Click({ Start-Effect $Ui.EffectList.SelectedItem.Tag })
    $Ui.StopAll.Add_Click({ Stop-Show; Set-Status 'Stopped.' })
    $Ui.StyleFlicker.Add_Checked({ Reset-Activity })
    $Ui.StyleBlip.Add_Checked({ Reset-Activity })
    $Ui.Speed.Add_ValueChanged({ Update-SpeedText })
}

function Register-SoundControls {
    $Ui.ChooseSound.Add_Click({ Select-Sound })
    $Ui.PlaySound.Add_Click({ if (Test-SoundPlaying) { Stop-Show; Set-Status 'Stopped.' } else { Start-Sound } })
    foreach ($mode in $ModeHints.Keys) { $Ui["Mode$mode"].Add_Checked({ $Ui.ModeHint.Text = $ModeHints[(Get-SoundMode)] }) }
}

function Register-EditorAndSetup {
    $Ui.AddStep.Add_Click({ Set-EditorFrames ($App.Frames + '0000') })
    $Ui.RemoveStep.Add_Click({ Set-EditorFrames $App.Frames[0..($App.Frames.Count - 2)] })
    $Ui.ClearCells.Add_Click({ Set-EditorFrames (@('0000') * $App.Frames.Count) })
    $Ui.CopyEffect.Add_Click({ Copy-SelectedEffect })
    $Ui.SavePattern.Add_Click({ Save-EditorPattern })
    $Ui.DeletePattern.Add_Click({ Remove-EditorPattern })
    $Ui.PlayPattern.Add_Click({ Start-Effect @{ Name = 'your pattern'; Pace = 1; Frames = $App.Frames } })
    $Ui.StartOrder.Add_Click({ Start-Ordering })
    $Ui.TestOrder.Add_Click({ Start-Effect $Effects[0] })
    $Ui.Reconnect.Add_Click({ Connect-Sticks })
    foreach ($button in $Ui.Positions.Children) { $button.Add_Click({ Set-Position $this.Tag }) }
}

function Update-SpeedText { $Ui.SpeedText.Text = '{0:0.#} / sec' -f $Ui.Speed.Value }

function Initialize-Window {
    $script:Ui = New-Ui
    $script:App = New-AppState
    Register-ManualControl
    Register-ShowControls
    Register-SoundControls
    Register-EditorAndSetup
    Update-EffectList
    Update-Cells
    Update-SpeedText
    $Ui.ModeHint.Text = $ModeHints.Step
    Set-Theme (Get-WindowsTheme)
    Reset-Setup
    $App.Timer = New-Object Windows.Threading.DispatcherTimer 'Render'
    $App.Timer.Interval = [TimeSpan]::FromMilliseconds($TickMs)
    $App.Timer.Add_Tick({ Update-App })
    $Ui.Window.Add_SourceInitialized({ $name = $App.Theme; $App.Theme = ''; Set-Theme $name })
    $Ui.Window.Add_ContentRendered({ Connect-Sticks; $App.Timer.Start() })
}

function Start-Window {
    Initialize-Window
    try {
        [void]$Ui.Window.ShowDialog()
    } finally {
        $App.Timer.Stop()
        $App.Player.Dispose()
        Close-Lights $App.Lights
    }
}

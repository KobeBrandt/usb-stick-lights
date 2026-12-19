# Built-in effects and the user's own patterns.
$PatternsPath = Join-Path $ProjectRoot 'patterns.json'

# One character per stick, from left to right: 1 = active (flicker or blip), 0 = steadily lit.
$Effects = @(
    @{ Name = 'Chase';        Pace = 1;   Frames = '1000', '0100', '0010', '0001' }
    @{ Name = 'Knight Rider'; Pace = 1;   Frames = '1000', '0100', '0010', '0001', '0010', '0100' }
    @{ Name = 'Wave';         Pace = 1;   Frames = '0000', '1000', '1100', '1110', '1111', '0111', '0011', '0001' }
    @{ Name = 'Fill';         Pace = 1;   Frames = '0000', '1000', '1100', '1110', '1111', '1110', '1100', '1000' }
    @{ Name = 'Blink';        Pace = 2;   Frames = '1111', '0000' }
    @{ Name = 'Alternate';    Pace = 1;   Frames = '1010', '0101' }
    @{ Name = 'Strobe';       Pace = 0.5; Frames = '1111', '0000' }
    @{ Name = 'Sparkle';      Pace = 1;   Frames = $null }
    @{ Name = 'Binary count'; Pace = 2;   Frames = 0..15 | ForEach-Object { [Convert]::ToString($_, 2).PadLeft(4, '0') } }
)

function Get-Frame($Effect, [int]$Step) {
    if ($Effect.Frames) { return $Effect.Frames[$Step % $Effect.Frames.Count] }
    -join (1..$StickCount | ForEach-Object { Get-Random -Maximum 2 })
}

function Read-Patterns {
    if (-not (Test-Path $PatternsPath)) { return }
    foreach ($pattern in (Get-Content $PatternsPath -Raw -Encoding UTF8 | ConvertFrom-Json).Patterns) {
        @{ Name = $pattern.Name; Pace = 1; Frames = @($pattern.Frames); Custom = $true }
    }
}

function Write-Patterns($Patterns) {
    $items = @($Patterns | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Frames = @($_.Frames) } })
    [pscustomobject]@{ Patterns = $items } | ConvertTo-Json -Depth 4 | Set-Content $PatternsPath -Encoding UTF8
}

function Save-Pattern([string]$Name, [string[]]$Frames) {
    if (-not $Name) { throw 'Give the pattern a name first.' }
    if ($Effects.Name -contains $Name) { throw "'$Name' is a built-in effect. Choose another name." }
    $others = @(Read-Patterns | Where-Object { $_.Name -ne $Name })
    Write-Patterns ($others + @{ Name = $Name; Frames = $Frames })
}

function Remove-Pattern([string]$Name) {
    Write-Patterns @(Read-Patterns | Where-Object { $_.Name -ne $Name })
}

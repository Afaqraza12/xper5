param(
    [Parameter(Mandatory=$true)][string]$Command,
    [string]$Port = "COM3",
    [int]$TimeoutSec = 10
)
$ErrorActionPreference = "Stop"
$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$sp.ReadTimeout = 500
$sp.WriteTimeout = 2000
$sp.DtrEnable = $true
$sp.RtsEnable = $true
$sp.NewLine = "`n"
$sp.Open()
try {
    Start-Sleep -Milliseconds 150
    $null = $sp.ReadExisting()
    $rand = Get-Random
    $marker = "__COM_DONE_${rand}__"
    $sp.WriteLine("$Command; echo __COM_DONE`"`"_${rand}__")
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $buf = New-Object System.Text.StringBuilder
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        try {
            $chunk = $sp.ReadExisting()
            if ($chunk) {
                $null = $buf.Append($chunk)
                if ($buf.ToString().Contains($marker)) { break }
            }
        } catch {}
        Start-Sleep -Milliseconds 50
    }
    $text = $buf.ToString()
    $idx = $text.IndexOf($marker)
    if ($idx -ge 0) {
        $echoEnd = $text.IndexOf("echo __COM_DONE")
        if ($echoEnd -ge 0) {
            $nl = $text.IndexOf("`n", $echoEnd)
            if ($nl -ge 0 -and $nl -lt $idx) {
                $text.Substring($nl + 1, $idx - $nl - 1).TrimEnd()
            } else {
                $text.Substring(0, $idx).TrimEnd()
            }
        } else {
            $text.Substring(0, $idx).TrimEnd()
        }
    } else {
        Write-Warning "Timed out waiting for marker; partial output:"
        $text
    }
} finally {
    if ($sp.IsOpen) { $sp.Close() }
}

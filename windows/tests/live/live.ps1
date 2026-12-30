. "$PSScriptRoot/kit.ps1"
(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 2
$before = Picture 'before'
$p = Start-Process $Exe -PassThru; $script:Started += $p; Start-Sleep 12
(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 3
$after = Picture 'vinyl'
$n = 0; foreach ($x in 0..19) { foreach ($y in 0..12) { $a = $before.GetPixel(150 + $x * 40, 20 + $y * 50); $b = $after.GetPixel(150 + $x * 40, 20 + $y * 50); if ([math]::Abs($a.R - $b.R) + [math]::Abs($a.G - $b.G) + [math]::Abs($a.B - $b.B) -gt 40) { $n++ } } }
Check 'the turntable is on the desktop' ($n -gt 150) "$n of 260 points changed"
$home2 = $before.GetPixel(38, 124); $now = $after.GetPixel(38, 124); Check 'the icons are in front' ([math]::Abs($home2.R - $now.R) + [math]::Abs($home2.G - $now.G) + [math]::Abs($home2.B - $now.B) -lt 60) "$home2 $now"
Get-Content "$env:LOCALAPPDATA/Vinyl/vinyl.log" | Select-Object -First 40
StopApp $p; Start-Sleep 3; $gone = Picture 'after'; $m = 0; foreach ($x in 0..19) { $a = $before.GetPixel(150 + $x * 40, 320); $b = $gone.GetPixel(150 + $x * 40, 320); if ([math]::Abs($a.R - $b.R) + [math]::Abs($a.G - $b.G) -gt 40) { $m++ } }
Check 'the wallpaper is back afterwards' ($m -eq 0) $m
Finish

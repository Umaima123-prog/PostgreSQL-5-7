# Runs the oversell-race regression test: setup, session A and session B
# overlapping, then the final stock check. Prints REGRESSION PASSED or
# REGRESSION FAILED and exits with 0 or 1. Full output: results\regression_run.txt
#
#   powershell -ExecutionPolicy Bypass -File task2_regression\run_regression.ps1
param(
  [string]$Psql = "C:\Program Files\PostgreSQL\18\bin\psql.exe",
  [string]$PgHost = "localhost",
  [int]$Port = 5433,
  [string]$User = "postgres",
  [string]$Db = "warehouse_training"
)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$out  = Join-Path $here "results"
New-Item -ItemType Directory -Force $out | Out-Null
$result = Join-Path $out "regression_run.txt"
$tmp = Join-Path $out "tmp"

function Start-PsqlSession($app, $file, $log) {
  $env:PGAPPNAME = $app
  $psqlArgs = @("-X", "-w", "-h", $PgHost, "-p", $Port, "-U", $User, "-d", $Db, "-f", "`"$file`"")
  $p = Start-Process -FilePath $Psql -ArgumentList $psqlArgs -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
  $null = $p.Handle   # keeps ExitCode available after the process ends
  $p
}

function Add-Log($title, $log, $code) {
  Add-Content $result "`n==================== $title (psql exit code $code) ===================="
  Get-Content $log | Add-Content $result
  if ((Test-Path "$log.err") -and (Get-Item "$log.err").Length -gt 0) {
    Add-Content $result "--- stderr (notices, warnings, errors) ---"
    Get-Content "$log.err" | Add-Content $result
  }
  $text = (Get-Content $log, "$log.err" -ErrorAction SilentlyContinue) -join "`n"
  Remove-Item $log, "$log.err" -ErrorAction SilentlyContinue
  $text
}

Set-Content $result "Oversell race regression test   $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Add-Content $result "Expected: B fails with 'insufficient stock ... requested 4, available 1'; final stock 5/4/1; only t-reg-a exists"

$s = Start-PsqlSession "reg_setup" (Join-Path $here "reg_setup.sql") "$tmp.s"; $s.WaitForExit()
$null = Add-Log "SETUP" "$tmp.s" $s.ExitCode

$a = Start-PsqlSession "reg_A" (Join-Path $here "reg_session_a.sql") "$tmp.a"
Start-Sleep -Milliseconds 1500    # A has reserved 4 and holds the row lock
$b = Start-PsqlSession "reg_B" (Join-Path $here "reg_session_b.sql") "$tmp.b"
$a.WaitForExit(); $b.WaitForExit()
$aText = Add-Log "SESSION A" "$tmp.a" $a.ExitCode
$bText = Add-Log "SESSION B" "$tmp.b" $b.ExitCode

$c = Start-PsqlSession "reg_check" (Join-Path $here "reg_check.sql") "$tmp.c"; $c.WaitForExit()
$cText = Add-Log "FINAL CHECK" "$tmp.c" $c.ExitCode

$passed = ($s.ExitCode -eq 0) -and ($a.ExitCode -eq 0) -and ($b.ExitCode -eq 0) -and ($c.ExitCode -eq 0) `
  -and ($bText -match "PASS \(session B\)") -and ($cText -match "PASS: final stock") `
  -and ($bText -notmatch "FAIL|did not overlap")

Remove-Item Env:PGAPPNAME -ErrorAction SilentlyContinue
$verdict = if ($passed) { "REGRESSION PASSED" } else { "REGRESSION FAILED" }
Add-Content $result "`n$verdict"
Write-Host "$verdict  (details: $result)"
if ($passed) { exit 0 } else { exit 1 }

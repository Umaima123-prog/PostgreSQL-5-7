# Task 1 runner: replays the idempotency race in three scenarios using two
# overlapping psql sessions plus a monitor session. Output goes to results\.
#
# Usage (password from %APPDATA%\postgresql\pgpass.conf or $env:PGPASSWORD):
#   powershell -ExecutionPolicy Bypass -File task1_ai_review\run_task1.ps1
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

function Start-PsqlSession($app, $file, [string[]]$vars, $log) {
  $env:PGAPPNAME = $app
  $psqlArgs = @("-X", "-w", "-h", $PgHost, "-p", $Port, "-U", $User, "-d", $Db, "-f", "`"$file`"")
  foreach ($v in $vars) { $psqlArgs += @("-v", $v) }
  Start-Process -FilePath $Psql -ArgumentList $psqlArgs -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
}

function Add-Log($target, $title, $log) {
  Add-Content $target "`n==================== $title ===================="
  Get-Content $log | Add-Content $target
  if ((Test-Path "$log.err") -and (Get-Item "$log.err").Length -gt 0) {
    Add-Content $target "--- stderr (errors and notices) ---"
    Get-Content "$log.err" | Add-Content $target
  }
  Remove-Item $log, "$log.err" -ErrorAction SilentlyContinue
}

$scenarios = @(
  @{ Name = "1_same_payload_A_commits";    Req = "t-ai-commit";   Action = "COMMIT";   QtyB = 4 },
  @{ Name = "2_same_payload_A_rolls_back"; Req = "t-ai-rollback"; Action = "ROLLBACK"; QtyB = 4 },
  @{ Name = "3_diff_payload_A_commits";    Req = "t-ai-mismatch"; Action = "COMMIT";   QtyB = 3 }
)

foreach ($s in $scenarios) {
  $result = Join-Path $out "scenario_$($s.Name).txt"
  Set-Content $result "Scenario $($s.Name)  (request id $($s.Req), A ends with $($s.Action), B quantity $($s.QtyB))"
  $tmp = Join-Path $out "tmp"

  $p = Start-PsqlSession "task1_setup" (Join-Path $here "task1_setup.sql") @() "$tmp.setup"; $p.WaitForExit()
  Add-Log $result "SETUP" "$tmp.setup"

  $a = Start-PsqlSession "task1_A" (Join-Path $here "task1_session_a.sql") @("req=$($s.Req)", "action=$($s.Action)") "$tmp.a"
  Start-Sleep -Milliseconds 1500          # A has reserved and is now sleeping inside its open transaction
  $b = Start-PsqlSession "task1_B" (Join-Path $here "task1_session_b.sql") @("req=$($s.Req)", "qty=$($s.QtyB)") "$tmp.b"
  Start-Sleep -Milliseconds 1500          # give B time to reach reserve_stock
  $m = Start-PsqlSession "task1_monitor" (Join-Path $here "task1_monitor.sql") @() "$tmp.m"; $m.WaitForExit()

  $a.WaitForExit(); $b.WaitForExit()
  Add-Log $result "SESSION A" "$tmp.a"
  Add-Log $result "SESSION B" "$tmp.b"
  Add-Log $result "MONITOR (taken about 1.5 s after B started, while A was still open)" "$tmp.m"

  $v = Start-PsqlSession "task1_verify" (Join-Path $here "task1_verify.sql") @() "$tmp.v"; $v.WaitForExit()
  Add-Log $result "FINAL STATE" "$tmp.v"
  Write-Host "Wrote $result"
}
Remove-Item Env:PGAPPNAME -ErrorAction SilentlyContinue

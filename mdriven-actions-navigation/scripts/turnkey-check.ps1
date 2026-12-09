<#
.SYNOPSIS
  Open MDriven Turnkey pages in headless Edge and report what the browser saw:
  console warnings and errors, JavaScript exceptions, failed or 4xx/5xx requests,
  error text on the page, and a screenshot per page.

.EXAMPLE
  # one-shot: start Edge, (log in), check, close Edge
  .\turnkey-check.ps1 -Pages AdminHome
  .\turnkey-check.ps1 -BaseUrl http://localhost:8182 -Pages OrderAdmin,ProductAdmin -User <email> -Pass <password>
  .\turnkey-check.ps1 -Pages ProductAdmin -Click 'Add product' -Probe "document.querySelectorAll('.tk-modal').length"

  # session: start and log in once, then each check reuses the open browser
  .\turnkey-check.ps1 -Start -User <email> -Pass <password>
  .\turnkey-check.ps1 -Pages OrderAdmin -NoShot -Steps "tk.card('ORD-016')"
  .\turnkey-check.ps1 -Here -NoShot -Steps "tk.click('Mark paid','ORD-016')","tk.card('ORD-016')"
  .\turnkey-check.ps1 -Stop

.NOTES
  -Pages takes a ViewModel name (opened as App#/<Name>/$null$), a path relative to -BaseUrl, or a full URL.
  Pass login details as parameters for a local prototype only; do not store them in the script or the skill.
  Turnkey only shows model changes after the Designer has saved and the prototype has restarted.
  turnkey-helpers.js (next to this script) is loaded into every page as window.tk for short -Steps.
#>
param(
  [string[]]$Pages = @('Index'),
  [string]$BaseUrl = 'http://localhost:8182',
  [string]$User = '',
  [string]$Pass = '',
  [string]$Click = '',          # label of a button or link to click on each page (icon text ignored)
  [string[]]$Steps = @(),       # JavaScript expressions run in order on each page; each result is printed
  [string]$Probe = '',          # JavaScript expression printed after the steps, e.g. a count of elements
  [int]$Wait = 10,              # most seconds to wait for a page to settle
  [int]$StepWait = 3,           # most seconds to wait after a click or step
  [switch]$FixedWait,           # always wait the full -Wait/-StepWait instead of stopping when the page is stable
  [int]$Width = 1400,
  [int]$Height = 1000,
  [string]$OutDir = (Get-Location).Path,
  [switch]$AllConsole,          # print every console message, not only warnings and errors
  [switch]$NoShot,
  [switch]$Start,               # start a browser that stays open (logs in if -User is given); later runs reuse it
  [switch]$Stop,                # close the browser started with -Start
  [switch]$Here,                # do not navigate: run -Click/-Steps/-Probe on the page the session is on
  [string]$Session = (Join-Path ([IO.Path]::GetTempPath()) 'turnkey-check-session.json'),
  [string]$Helpers = (Join-Path $PSScriptRoot 'turnkey-helpers.js')
)
$ErrorActionPreference = 'Stop'

function Stop-Edge($prof) {
  Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*$prof*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Milliseconds 500
  Remove-Item $prof -Recurse -Force -ErrorAction SilentlyContinue
}
function Get-Tabs($port) { try { Invoke-RestMethod "http://127.0.0.1:$port/json" -TimeoutSec 3 } catch { $null } }

# ---- session state ----
$state = $null
if (Test-Path $Session) {
  $state = Get-Content $Session -Raw | ConvertFrom-Json
  if (-not (Get-Tabs $state.port)) { Stop-Edge $state.profile; Remove-Item $Session -Force; $state = $null }
}
if ($Stop) {
  if ($state) { Stop-Edge $state.profile; Remove-Item $Session -Force; 'session closed' } else { 'no session running' }
  return
}
if ($state -and -not $PSBoundParameters.ContainsKey('BaseUrl')) { $BaseUrl = $state.baseUrl }
$BaseUrl = $BaseUrl.TrimEnd('/')
if ($state -and $state.baseUrl -ne $BaseUrl) { throw "Session is open on $($state.baseUrl); run -Stop first to use $BaseUrl." }
if ($Here -and -not $state) { throw '-Here needs a session; run -Start first.' }
if ($Start -and -not $PSBoundParameters.ContainsKey('Pages')) { $Pages = @() }
$keep = [bool]($Start -or $state)

if ($state) {
  $port = $state.port
} else {
  $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
  if (-not $edge) { throw 'Microsoft Edge (msedge.exe) not found.' }
  $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0); $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
  $prof = Join-Path ([IO.Path]::GetTempPath()) "turnkey-check-$([guid]::NewGuid().ToString('N').Substring(0,8))"
  [void](Start-Process $edge -ArgumentList '--headless=new', '--disable-gpu', "--remote-debugging-port=$port", "--user-data-dir=$prof", "--window-size=$Width,$Height", 'about:blank' -PassThru)
  if ($Start) {
    $state = [pscustomobject]@{ port = $port; profile = $prof; baseUrl = $BaseUrl }
    $state | ConvertTo-Json | Set-Content $Session -Encoding utf8
  }
}
$script:events = New-Object System.Collections.ArrayList

function Resolve-PageUrl($page) {
  if ($page -match '^https?://') { return $page }
  if ($page -match '[/#?]') { return "$BaseUrl/$($page.TrimStart('/'))" }
  return "$BaseUrl/App#/$page/`$null`$"
}
function Js-String($s) { "'" + ($s -replace '\\', '\\' -replace "'", "\'") + "'" }

try {
  $tabs = $null
  for ($i = 0; $i -lt 40 -and -not $tabs; $i++) { if ($i) { Start-Sleep -Milliseconds 500 }; $tabs = Get-Tabs $port }
  $wsUrl = ($tabs | Where-Object { $_.type -eq 'page' } | Select-Object -First 1).webSocketDebuggerUrl
  $ws = New-Object System.Net.WebSockets.ClientWebSocket
  $ws.ConnectAsync([Uri]$wsUrl, [Threading.CancellationToken]::None).Wait()
  $script:id = 0
  function Send-Cdp($method, $params = @{}) {
    $script:id++
    $msg = @{ id = $script:id; method = $method; params = $params } | ConvertTo-Json -Depth 8 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($msg)
    $ws.SendAsync((New-Object ArraySegment[byte] -ArgumentList @(, $bytes)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
    while ($true) {
      $buf = New-Object byte[] 4194304; $sb = New-Object Text.StringBuilder
      do { $seg = New-Object ArraySegment[byte] -ArgumentList @(, $buf); $r = $ws.ReceiveAsync($seg, [Threading.CancellationToken]::None).Result; [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $r.Count)) } while (-not $r.EndOfMessage)
      $o = $sb.ToString() | ConvertFrom-Json
      if ($o.id -eq $script:id) { return $o }
      if ($o.method) { [void]$script:events.Add($o) }
    }
  }
  function Eval-Js($js) {
    $res = (Send-Cdp 'Runtime.evaluate' @{ expression = $js; returnByValue = $true }).result
    if ($res.exceptionDetails) { return "JS error: $($res.exceptionDetails.exception.description)" }
    $v = $res.result.value
    if ($null -ne $v -and $v -isnot [string] -and $v -isnot [ValueType]) { return ($v | ConvertTo-Json -Depth 5 -Compress) }
    $v
  }
  # keep reading events while waiting, so console output and requests are not lost
  function Pump($seconds) { for ($k = 0; $k -lt $seconds * 2; $k++) { Start-Sleep -Milliseconds 500; [void](Eval-Js '1') } }
  # wait until the page stops changing (same text and element count for 1.5 s), at most $seconds
  function Wait-Settled($seconds) {
    if ($FixedWait) { Pump $seconds; return }
    $last = ''; $same = 0
    for ($k = 0; $k -lt $seconds * 2; $k++) {
      Start-Sleep -Milliseconds 500
      $sig = Eval-Js "document.readyState+':'+document.querySelectorAll('*').length+':'+(document.body?document.body.innerText.length:0)"
      if ($sig -eq $last -and $sig -like 'complete:*') { $same++ } else { $same = 0; $last = $sig }
      if ($same -ge 3 -and $k -ge 3) { return }
    }
  }
  function Load-Helpers { if (Test-Path $Helpers) { $r = Eval-Js ([IO.File]::ReadAllText($Helpers)); if ($r -ne 'tk ready') { "  helpers: $r" } } }

  function Write-Report {
    $reqs = @{}
    foreach ($e in $script:events) {
      switch ($e.method) {
        'Runtime.consoleAPICalled' {
          $text = (($e.params.args | ForEach-Object { if ($null -ne $_.value) { $_.value } else { $_.description } }) -join ' ')
          if ($text.Length -gt 600) { $text = $text.Substring(0, 600) }
          if ($AllConsole -or $e.params.type -in 'error', 'warning', 'assert' -or $text -match 'LOSTCONTEXT|not a type name|exception') { "  console $($e.params.type): $text" }
        }
        'Runtime.exceptionThrown' { "  EXCEPTION: $($e.params.exceptionDetails.text) $($e.params.exceptionDetails.exception.description)" }
        'Log.entryAdded' { if ($e.params.entry.level -eq 'error' -and $e.params.entry.text -notmatch 'Permissions policy violation: unload') { "  browser error: $($e.params.entry.text) $($e.params.entry.url)" } }
        'Network.requestWillBeSent' { $reqs[$e.params.requestId] = "$($e.params.request.method) $($e.params.request.url)" }
        'Network.responseReceived' { if ($e.params.response.status -ge 400) { "  HTTP $($e.params.response.status): $($e.params.response.url)" } }
        'Network.loadingFailed' { if ($e.params.errorText -ne 'net::ERR_ABORTED') { "  request failed: $($reqs[$e.params.requestId]) $($e.params.errorText)" } }
      }
    }
    $script:events.Clear()
  }

  [void](Send-Cdp 'Page.enable'); [void](Send-Cdp 'Runtime.enable'); [void](Send-Cdp 'Network.enable'); [void](Send-Cdp 'Log.enable')
  if (-not $keep) { [void](Send-Cdp 'Network.setCacheDisabled' @{ cacheDisabled = $true }) }
  if (-not $Here) { [void](Send-Cdp 'Emulation.setDeviceMetricsOverride' @{ width = $Width; height = $Height; deviceScaleFactor = 1; mobile = ($Width -lt 600) }) }
  $script:events.Clear()

  if ($User) {
    [void](Send-Cdp 'Page.navigate' @{ url = "$BaseUrl/Account/Login" })
    Wait-Settled 8
    $login = @"
(function(){var i=[...document.querySelectorAll('input')].filter(x=>x.type!='checkbox'&&x.type!='hidden'&&x.offsetParent);if(i.length<2)return 'no login form at '+location.href;
function setv(e,v){var d=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');d.set.call(e,v);e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));}
setv(i[0],$(Js-String $User));setv(i[1],$(Js-String $Pass));
var b=[...document.querySelectorAll('button,input[type=submit]')].find(x=>/log ?in|sign ?in/i.test(x.innerText||x.value||''));if(!b)return 'no login button';b.click();return 'submitted';})()
"@
    "LOGIN: $(Eval-Js $login)"
    Wait-Settled 8
    $after = Eval-Js 'location.href'
    if ($after -match '/Account/Login') { "LOGIN FAILED: still on $after" } else { "LOGIN OK: now on $after" }
    $script:events.Clear()
  }
  if ($Start) { "SESSION: Edge stays open on port $port (state in $Session); run -Stop to close it" }

  $targets = if ($Here) { @('(current page)') } else { $Pages }
  foreach ($page in $targets) {
    if ($Here) {
      "=== $(Eval-Js 'location.href')"
    } else {
      $url = Resolve-PageUrl $page
      "=== $page  ($url)"
      [void](Send-Cdp 'Page.navigate' @{ url = $url })
      Wait-Settled $Wait
      "  url now: $(Eval-Js 'location.href')"
    }
    Load-Helpers
    if ($Click) {
      "  click '$Click': $(Eval-Js "tk.click($(Js-String $Click))")"
      Wait-Settled $StepWait
    }
    $n = 0
    foreach ($st in $Steps) { $n++; Load-Helpers; "  step ${n}: $(Eval-Js $st)"; Wait-Settled $StepWait }
    if ($Probe) { Load-Helpers; "  probe: $(Eval-Js $Probe)" }
    $errText = Eval-Js "[...document.querySelectorAll('body *')].filter(e=>e.children.length==0&&e.offsetParent&&/not a type name|exception|error \d{3}|access denied/i.test(e.innerText||'')).map(e=>e.innerText.trim().slice(0,300)).slice(0,10).join(' || ')"
    if ($errText) { "  ERROR TEXT ON PAGE: $errText" }
    Write-Report
    if (-not $NoShot) {
      $name = if ($Here) { 'here' } else { $page }
      $file = Join-Path $OutDir ("turnkey-" + ($name -replace '[^A-Za-z0-9]+', '_').Trim('_') + ".png")
      $shot = Send-Cdp 'Page.captureScreenshot' @{ format = 'png' }
      [IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($shot.result.data))
      "  screenshot: $file"
    }
  }
} finally {
  try { $ws.Dispose() } catch {}
  if (-not $keep) { Stop-Edge $prof }
}

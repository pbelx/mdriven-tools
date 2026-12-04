<#
.SYNOPSIS
  Open MDriven Turnkey pages in headless Edge and report what the browser saw:
  console warnings and errors, JavaScript exceptions, failed or 4xx/5xx requests,
  error text on the page, and a screenshot per page.

.EXAMPLE
  .\turnkey-check.ps1 -Pages AdminHome
  .\turnkey-check.ps1 -BaseUrl http://localhost:8182 -Pages OrderAdmin,ProductAdmin -User <email> -Pass <password>
  .\turnkey-check.ps1 -Pages ProductAdmin -Click 'Add product' -Probe "document.querySelectorAll('.tk-modal').length"
  .\turnkey-check.ps1 -Pages 'Turnkey/WAct?actionref=ShopProductGrid' -Width 390 -Height 844

.NOTES
  -Pages takes a ViewModel name (opened as App#/<Name>/$null$), a path relative to -BaseUrl, or a full URL.
  Pass login details as parameters for a local prototype only; do not store them in the script or the skill.
  Turnkey only shows model changes after the Designer has saved and the prototype has restarted.
#>
param(
  [string[]]$Pages = @('Index'),
  [string]$BaseUrl = 'http://localhost:8182',
  [string]$User = '',
  [string]$Pass = '',
  [string]$Click = '',          # label of a button or link to click on each page (case-insensitive, exact text)
  [string[]]$Steps = @(),       # JavaScript expressions run in order on each page; each result is printed
  [string]$Probe = '',          # JavaScript expression printed after the steps, e.g. a count of elements
  [int]$Wait = 10,              # seconds to wait after opening a page
  [int]$StepWait = 3,           # seconds to wait after a click or step
  [int]$Width = 1400,
  [int]$Height = 1000,
  [string]$OutDir = (Get-Location).Path,
  [switch]$AllConsole,          # print every console message, not only warnings and errors
  [switch]$NoShot
)
$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $edge) { throw 'Microsoft Edge (msedge.exe) not found.' }
$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0); $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
$prof = Join-Path ([IO.Path]::GetTempPath()) "turnkey-check-$([guid]::NewGuid().ToString('N').Substring(0,8))"
$p = Start-Process $edge -ArgumentList '--headless=new', '--disable-gpu', "--remote-debugging-port=$port", "--user-data-dir=$prof", "--window-size=$Width,$Height", 'about:blank' -PassThru
$script:events = New-Object System.Collections.ArrayList

function Resolve-PageUrl($page) {
  if ($page -match '^https?://') { return $page }
  if ($page -match '[/#?]') { return "$BaseUrl/$($page.TrimStart('/'))" }
  return "$BaseUrl/App#/$page/`$null`$"
}
function Js-String($s) { "'" + ($s -replace '\\', '\\' -replace "'", "\'") + "'" }

try {
  $tabs = $null
  for ($i = 0; $i -lt 40 -and -not $tabs; $i++) { Start-Sleep -Milliseconds 500; try { $tabs = Invoke-RestMethod "http://127.0.0.1:$port/json" } catch {} }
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
  function Eval-Js($js) { (Send-Cdp 'Runtime.evaluate' @{ expression = $js; returnByValue = $true }).result.result.value }
  # keep reading events while waiting, so console output and requests are not lost
  function Pump($seconds) { for ($k = 0; $k -lt $seconds * 2; $k++) { Start-Sleep -Milliseconds 500; [void](Eval-Js '1') } }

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
  [void](Send-Cdp 'Network.setCacheDisabled' @{ cacheDisabled = $true })
  [void](Send-Cdp 'Emulation.setDeviceMetricsOverride' @{ width = $Width; height = $Height; deviceScaleFactor = 1; mobile = ($Width -lt 600) })

  if ($User) {
    [void](Send-Cdp 'Page.navigate' @{ url = "$BaseUrl/Account/Login" })
    Pump 6
    $login = @"
(function(){var i=[...document.querySelectorAll('input')].filter(x=>x.type!='checkbox'&&x.type!='hidden'&&x.offsetParent);if(i.length<2)return 'no login form at '+location.href;
function setv(e,v){var d=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');d.set.call(e,v);e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));}
setv(i[0],$(Js-String $User));setv(i[1],$(Js-String $Pass));
var b=[...document.querySelectorAll('button,input[type=submit]')].find(x=>/log ?in|sign ?in/i.test(x.innerText||x.value||''));if(!b)return 'no login button';b.click();return 'submitted';})()
"@
    "LOGIN: $(Eval-Js $login)"
    Pump 6
    $after = Eval-Js 'location.href'
    if ($after -match '/Account/Login') { "LOGIN FAILED: still on $after" } else { "LOGIN OK: now on $after" }
    $script:events.Clear()
  }

  foreach ($page in $Pages) {
    $url = Resolve-PageUrl $page
    "=== $page  ($url)"
    [void](Send-Cdp 'Page.navigate' @{ url = $url })
    Pump $Wait
    "  url now: $(Eval-Js 'location.href')"
    if ($Click) {
      $js = "(function(){var t=$(Js-String $Click).toLowerCase();var b=[...document.querySelectorAll('button,a,[role=button]')].find(x=>x.offsetParent&&(x.innerText||'').trim().toLowerCase()==t);if(!b)return 'not found';b.click();return 'clicked';})()"
      "  click '$Click': $(Eval-Js $js)"
      Pump $StepWait
    }
    $n = 0
    foreach ($st in $Steps) { $n++; "  step ${n}: $(Eval-Js $st)"; Pump $StepWait }
    if ($Probe) { "  probe: $(Eval-Js $Probe)" }
    $errText = Eval-Js "[...document.querySelectorAll('body *')].filter(e=>e.children.length==0&&e.offsetParent&&/not a type name|exception|error \d{3}|access denied/i.test(e.innerText||'')).map(e=>e.innerText.trim().slice(0,300)).slice(0,10).join(' || ')"
    if ($errText) { "  ERROR TEXT ON PAGE: $errText" }
    Write-Report
    if (-not $NoShot) {
      $file = Join-Path $OutDir ("turnkey-" + ($page -replace '[^A-Za-z0-9]+', '_').Trim('_') + ".png")
      $shot = Send-Cdp 'Page.captureScreenshot' @{ format = 'png' }
      [IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($shot.result.data))
      "  screenshot: $file"
    }
  }
} finally {
  try { $ws.Dispose() } catch {}
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -ge $p.StartTime } | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
  Remove-Item $prof -Recurse -Force -ErrorAction SilentlyContinue
}

# marks.ps1: read and write the prototype marks store (the same store the website uses). For Claude / MCP sessions.
#   marks.ps1 todo                       what is left: changes to review and changes to present
#   marks.ps1 status                     every tracked change: app, frame, screen, Updated/Presented, reviewed or not
#   marks.ps1 raw                        the store as JSON
#   marks.ps1 register <tagId> <dotId> <app> <frameId> "<frame name>" <SCREEN> "<what changed>"
#        a new change on a screen: Updated + needs review. If that screen is still Updated, the new text is ADDED to the old.
#        <frameId> = the top-level board id (what the prototype shows), never the screen frame inside it. <dotId> may be '-'.
#   marks.ps1 presented <tagId | app> [-Undo]     mark one change, or every change of an app, as Presented (what his click does)
#   marks.ps1 reviewed  <tagId | app> [-Undo]     mark the review dot(s) green
#   marks.ps1 forget <tagId>                     drop a change from the list (after deleting its tag and dot in Figma)
#   marks.ps1 set <nodeId> <variantId> <frameId>  low level: one mark state
# The Figma file keeps the look as drawn; the website puts the saved state on top. After changing a mark instance in the
# Figma file, always also write it here (register, presented, reviewed or set), or the website shows the old state.
# Config (file key, app keys, variant ids) is read from config.json next to the website (-Config to point elsewhere).
param([Parameter(Position=0)][string]$Cmd = 'todo',
      [Parameter(Position=1, ValueFromRemainingArguments=$true)][string[]]$Args2,
      [string]$Config = 'D:\CLAUDE\ASDP\wireframes\change_tags\site\config.json',
      [switch]$Undo)
$ErrorActionPreference = 'Stop'
$STORE = 'https://script.google.com/macros/s/AKfycbym_1MEnjF4rDbMt1bv4UvA4fiKRAR8JtlnoEEsgCrjJS6UY9MjmZa7wo3TzjoU9Q0m/exec'
$cfg = [IO.File]::ReadAllText($Config, [Text.Encoding]::UTF8) | ConvertFrom-Json
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-Store {
  $wc = New-Object Net.WebClient; $wc.Encoding = [Text.Encoding]::UTF8
  $wc.DownloadString($STORE + '?file=' + [uri]::EscapeDataString($cfg.file)) | ConvertFrom-Json
}
function Send-Row($node, $value, $frame) {
  $body = @{ file = $cfg.file; nodeId = "'" + $node; variantId = "'" + $value; frameId = "'" + $frame } | ConvertTo-Json -Compress
  $r = Invoke-RestMethod -Uri $STORE -Method Post -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
  if (-not $r.ok) { throw "store refused: $($r.error)" }
}
function Get-Items {
  $m = (Get-Store).marks
  $P = $cfg.tag.presented[0]; $R = $cfg.dot.reviewed[0]
  foreach ($p in $m.PSObject.Properties) {
    if (-not $p.Name.StartsWith('reg|')) { continue }
    $r = $p.Value.v | ConvertFrom-Json; $tag = $p.Name.Substring(4)
    if (-not $r.app) { continue }   # forgotten
    $ts = if ($m.$tag) { $m.$tag.v } else { $r.tagState }
    $ds = if ($r.dot -and $m.($r.dot)) { $m.($r.dot).v } else { $r.dotState }
    [pscustomobject]@{ App = $r.app; Frame = $r.frame; Screen = $r.screen
      Status = $(if ($ts -eq $P) { 'Presented' } else { 'Updated' })
      Reviewed = $(if (-not $r.dot) { '-' } elseif ($ds -eq $R) { 'yes' } else { 'NO' })
      Tag = $tag; Dot = $r.dot; FrameId = $r.frameId; Changed = $r.desc; Reg = $r }
  }
}
function Select-Target($what) {
  $all = @(Get-Items)
  $hit = @($all | Where-Object { $_.Tag -eq $what -or $_.App -eq $what })
  if (-not $hit) { throw "no tracked change with tag id or app '$what'" }
  $hit
}
$show = { param($rows) if (-not $rows) { 'Nothing.' } else { $rows | Sort-Object App, Frame, Screen | Format-Table App, Frame, Screen, Status, Reviewed, Tag, Dot, Changed -AutoSize -Wrap | Out-String -Width 220 } }

switch ($Cmd) {
  'raw'    { Get-Store | ConvertTo-Json -Depth 6 }
  'status' { & $show @(Get-Items) }
  'todo'   {
    $all = @(Get-Items)
    'To review:';  & $show @($all | Where-Object Reviewed -eq 'NO')
    'To present:'; & $show @($all | Where-Object Status -eq 'Updated')
  }
  'set' {
    if ($Args2.Count -lt 3) { throw 'set <nodeId> <variantId> <frameId>' }
    Send-Row $Args2[0] $Args2[1] $Args2[2]; "set $($Args2[0]) = $($Args2[1])"
  }
  'presented' {
    if ($Args2.Count -lt 1) { throw 'presented <tagId | app> [-Undo]' }
    $v = if ($Undo) { $cfg.tag.updated[0] } else { $cfg.tag.presented[0] }
    foreach ($i in Select-Target $Args2[0]) { Send-Row $i.Tag $v $i.FrameId; "$($i.App) $($i.Frame) $($i.Screen): $(if ($Undo) {'Updated'} else {'Presented'})" }
  }
  'reviewed' {
    if ($Args2.Count -lt 1) { throw 'reviewed <tagId | app> [-Undo]' }
    $v = if ($Undo) { $cfg.dot.open[0] } else { $cfg.dot.reviewed[0] }
    foreach ($i in Select-Target $Args2[0]) { if ($i.Dot) { Send-Row $i.Dot $v $i.FrameId; "$($i.App) $($i.Frame) $($i.Screen): $(if ($Undo) {'needs review'} else {'reviewed'})" } }
  }
  'register' {
    if ($Args2.Count -lt 7) { throw 'register <tagId> <dotId|-> <app> <frameId> "<frame name>" <SCREEN> "<what changed>"' }
    $tag, $dot, $app, $frame, $fname, $screen, $desc = $Args2[0..6]
    if ($dot -eq '-') { $dot = '' }
    if (-not ($cfg.apps | Where-Object key -eq $app)) { throw "unknown app '$app' (config.json keys: $($cfg.apps.key -join ', '))" }
    $old = @(Get-Items) | Where-Object Tag -eq $tag
    if ($old -and $old.Status -eq 'Updated' -and $old.Changed -and $old.Changed -ne $desc) { $desc = $old.Changed + ' ' + $desc }  # not presented yet: keep the earlier change too
    $info = @{ app = $app; frameId = $frame; frame = $fname; screen = $screen; desc = $desc; dot = $dot
               tagState = $cfg.tag.updated[0]; dotState = $cfg.dot.open[0]; time = (Get-Date).ToString('s') } | ConvertTo-Json -Compress
    Send-Row ('reg|' + $tag) $info $frame
    Send-Row $tag $cfg.tag.updated[0] $frame
    if ($dot) { Send-Row $dot $cfg.dot.open[0] $frame }
    "registered $tag ($app, $fname, $screen): Updated, needs review. Text: $desc"
    'Also set the same text as the Description in the tag instance in Figma, and the instance to Updated / not reviewed.'
  }
  'forget' {
    if ($Args2.Count -lt 1) { throw 'forget <tagId>' }
    $i = @(Get-Items) | Where-Object Tag -eq $Args2[0]; if (-not $i) { throw "no tracked change $($Args2[0])" }
    Send-Row ('reg|' + $i.Tag) '{}' $i.FrameId; "forgot $($i.Tag) ($($i.App) $($i.Frame) $($i.Screen)); delete the instances in Figma too"
  }
  default { throw "unknown command '$Cmd' (todo, status, raw, register, presented, reviewed, forget, set)" }
}

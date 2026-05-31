param(
  [string]$ConfigPath = (Join-Path $PSScriptRoot "..\config\routes.local.json"),
  [switch]$CopyPathToClipboard = $true
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Resolve-AbsolutePath {
  param(
    [Parameter(Mandatory = $true)][string]$Value,
    [Parameter(Mandatory = $true)][string]$ConfigDirectory
  )

  $expanded = [Environment]::ExpandEnvironmentVariables($Value)
  if ([System.IO.Path]::IsPathRooted($expanded)) {
    return $expanded
  }

  return [System.IO.Path]::GetFullPath((Join-Path $ConfigDirectory $expanded))
}

function Get-RouteConfiguration {
  param([Parameter(Mandatory = $true)][string]$Path)

  if (-not (Test-Path -LiteralPath $Path)) {
    throw "Config file not found: $Path"
  }

  $resolvedConfigPath = (Resolve-Path -LiteralPath $Path).Path
  $raw = Get-Content -LiteralPath $resolvedConfigPath -Raw
  $config = $raw | ConvertFrom-Json -Depth 30
  $configDirectory = Split-Path -Parent $resolvedConfigPath

  if (-not $config.sourceDirectory) {
    throw "Config must include 'sourceDirectory'."
  }
  if (-not $config.defaultTarget) {
    throw "Config must include 'defaultTarget'."
  }

  $sourceDirectory = Resolve-AbsolutePath -Value $config.sourceDirectory -ConfigDirectory $configDirectory
  $defaultTarget = Resolve-AbsolutePath -Value $config.defaultTarget -ConfigDirectory $configDirectory
  $extensions = @()
  if ($config.extensions) {
    foreach ($extension in $config.extensions) {
      $normalized = ($extension.ToString().Trim().ToLowerInvariant())
      if (-not $normalized.StartsWith(".")) {
        $normalized = ".$normalized"
      }
      $extensions += $normalized
    }
  } else {
    $extensions = @(".png", ".jpg", ".jpeg", ".webp")
  }

  $routes = @()
  if ($config.routes) {
    foreach ($route in $config.routes) {
      if (-not $route.name) {
        throw "Each route must include a 'name'."
      }
      if (-not $route.target) {
        throw "Route '$($route.name)' must include a 'target'."
      }

      $priority = 0
      if ($null -ne $route.priority) {
        $priority = [int]$route.priority
      }

      $routes += [pscustomobject]@{
        name = $route.name
        target = Resolve-AbsolutePath -Value $route.target -ConfigDirectory $configDirectory
        processNameRegex = $route.processNameRegex
        windowTitleRegex = $route.windowTitleRegex
        priority = $priority
      }
    }
  }

  $sortedRoutes = $routes | Sort-Object -Property priority -Descending
  return [pscustomobject]@{
    sourceDirectory = $sourceDirectory
    defaultTarget = $defaultTarget
    extensions = $extensions
    routes = $sortedRoutes
  }
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class ForegroundWindowApi {
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
}
"@

function Get-ActiveWindowContext {
  $handle = [ForegroundWindowApi]::GetForegroundWindow()
  $processId = [uint32]0
  [void][ForegroundWindowApi]::GetWindowThreadProcessId($handle, [ref]$processId)

  $builder = New-Object System.Text.StringBuilder 1024
  [void][ForegroundWindowApi]::GetWindowText($handle, $builder, $builder.Capacity)
  $windowTitle = $builder.ToString()

  $processName = ""
  if ($processId -gt 0) {
    $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
    if ($process) {
      $processName = $process.ProcessName
    }
  }

  return [pscustomobject]@{
    processId = $processId
    processName = $processName
    windowTitle = $windowTitle
  }
}

function Resolve-TargetRoute {
  param(
    [Parameter(Mandatory = $true)]$Context,
    [Parameter(Mandatory = $true)]$Configuration
  )

  foreach ($route in $Configuration.routes) {
    if ($route.processNameRegex) {
      if ([string]::IsNullOrWhiteSpace($Context.processName) -or ($Context.processName -notmatch $route.processNameRegex)) {
        continue
      }
    }
    if ($route.windowTitleRegex) {
      if ([string]::IsNullOrWhiteSpace($Context.windowTitle) -or ($Context.windowTitle -notmatch $route.windowTitleRegex)) {
        continue
      }
    }

    return [pscustomobject]@{
      routeName = $route.name
      target = $route.target
      matchedBy = "rule"
    }
  }

  return [pscustomobject]@{
    routeName = "default"
    target = $Configuration.defaultTarget
    matchedBy = "fallback"
  }
}

function Wait-ForUnlockedFile {
  param([Parameter(Mandatory = $true)][string]$Path)

  for ($i = 0; $i -lt 60; $i++) {
    try {
      $stream = [System.IO.File]::Open($Path, "Open", "ReadWrite", "None")
      $stream.Close()
      return $true
    } catch {
      Start-Sleep -Milliseconds 100
    }
  }

  return $false
}

function New-DestinationPath {
  param(
    [Parameter(Mandatory = $true)][string]$TargetDirectory,
    [Parameter(Mandatory = $true)][string]$SourcePath
  )

  $baseName = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
  $safeBase = ($baseName -replace "[^A-Za-z0-9._-]", "_")
  $extension = [System.IO.Path]::GetExtension($SourcePath)
  if ([string]::IsNullOrWhiteSpace($extension)) {
    $extension = ".png"
  }

  $stamp = Get-Date -Format "yyyyMMdd-HHmmss-fff"
  $candidate = Join-Path $TargetDirectory "$stamp-$safeBase$extension"
  $counter = 1
  while (Test-Path -LiteralPath $candidate) {
    $candidate = Join-Path $TargetDirectory "$stamp-$safeBase-$counter$extension"
    $counter++
  }

  return $candidate
}

function Route-Screenshot {
  param(
    [Parameter(Mandatory = $true)][string]$SourcePath,
    [Parameter(Mandatory = $true)]$Configuration,
    [Parameter(Mandatory = $true)][bool]$CopyToClipboard
  )

  if (-not (Test-Path -LiteralPath $SourcePath)) {
    return
  }

  if (-not (Wait-ForUnlockedFile -Path $SourcePath)) {
    Write-Warning "[router] File stayed locked too long: $SourcePath"
    return
  }

  $context = Get-ActiveWindowContext
  $resolvedRoute = Resolve-TargetRoute -Context $context -Configuration $Configuration
  New-Item -ItemType Directory -Force -Path $resolvedRoute.target | Out-Null

  $destination = New-DestinationPath -TargetDirectory $resolvedRoute.target -SourcePath $SourcePath
  Move-Item -LiteralPath $SourcePath -Destination $destination -Force

  $metadata = [pscustomobject]@{
    sourceFile = $SourcePath
    destinationFile = $destination
    routedAt = (Get-Date).ToString("o")
    routeName = $resolvedRoute.routeName
    routeType = $resolvedRoute.matchedBy
    activeWindow = [pscustomobject]@{
      processName = $context.processName
      processId = $context.processId
      windowTitle = $context.windowTitle
    }
  }

  $metadataPath = "$destination.route.json"
  $metadata | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $metadataPath -Encoding UTF8

  if ($CopyToClipboard) {
    Set-Clipboard -Value $destination
  }

  Write-Host "[router][$($resolvedRoute.routeName)] moved -> $destination"
}

$configuration = Get-RouteConfiguration -Path $ConfigPath
if (-not (Test-Path -LiteralPath $configuration.sourceDirectory)) {
  Write-Warning "[router] Source directory did not exist; creating it: $($configuration.sourceDirectory)"
  New-Item -ItemType Directory -Force -Path $configuration.sourceDirectory | Out-Null
}

New-Item -ItemType Directory -Force -Path $configuration.defaultTarget | Out-Null
$allowedExtensions = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($extension in $configuration.extensions) {
  [void]$allowedExtensions.Add($extension)
}

$processed = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

Get-ChildItem -LiteralPath $configuration.sourceDirectory -File -ErrorAction SilentlyContinue | ForEach-Object {
  if ($allowedExtensions.Contains($_.Extension.ToLowerInvariant())) {
    Route-Screenshot -SourcePath $_.FullName -Configuration $configuration -CopyToClipboard $CopyPathToClipboard.IsPresent
  }
}

$watcher = [System.IO.FileSystemWatcher]::new($configuration.sourceDirectory, "*.*")
$watcher.IncludeSubdirectories = $false
$watcher.NotifyFilter = [System.IO.NotifyFilters]"FileName, LastWrite, CreationTime"
$watcher.EnableRaisingEvents = $true

Write-Host "[router] source : $($configuration.sourceDirectory)"
Write-Host "[router] default: $($configuration.defaultTarget)"
Write-Host "[router] watching for: $($configuration.extensions -join ', ')"
Write-Host "[router] Press Ctrl+C to stop."

try {
  while ($true) {
    $change = $watcher.WaitForChanged([System.IO.WatcherChangeTypes]"Created,Renamed", 1000)
    if ($change.TimedOut) {
      continue
    }

    $fullPath = Join-Path $configuration.sourceDirectory $change.Name
    $extension = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
    if (-not $allowedExtensions.Contains($extension)) {
      continue
    }

    if ($processed.Contains($fullPath)) {
      continue
    }
    [void]$processed.Add($fullPath)

    try {
      Route-Screenshot -SourcePath $fullPath -Configuration $configuration -CopyToClipboard $CopyPathToClipboard.IsPresent
    } catch {
      Write-Warning "[router] failed for '$fullPath': $($_.Exception.Message)"
    }
  }
} finally {
  $watcher.EnableRaisingEvents = $false
  $watcher.Dispose()
}

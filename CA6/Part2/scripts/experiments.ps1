# Executar a partir de qualquer pasta. Requer as quatro VMs já provisionadas.
$ErrorActionPreference = 'Stop'
$env:CA6_PART2 = '1'
$part2 = Split-Path $PSScriptRoot -Parent
$out = Join-Path $part2 ('evidence/' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force $out | Out-Null
function Query([string]$expr) {
    (Invoke-RestMethod ('http://localhost:9090/api/v1/query?query=' + [uri]::EscapeDataString($expr))).data.result
}
function Save-State([string]$name) {
    $state = [ordered]@{
        timestamp = (Get-Date).ToUniversalTime().ToString('o')
        targets = (Invoke-RestMethod 'http://localhost:9090/api/v1/targets').data
        rules = (Invoke-RestMethod 'http://localhost:9090/api/v1/rules').data
        alerts = (Invoke-RestMethod 'http://localhost:9090/api/v1/alerts').data
        alertmanager = (Invoke-RestMethod 'http://localhost:9093/api/v2/alerts')
        groups = (Invoke-RestMethod 'http://localhost:9093/api/v2/alerts/groups')
        cpu = @(Query 'instance:node_cpu_utilization:ratio')
        availability = @(Query 'up')
    }
    $state | ConvertTo-Json -Depth 40 | Set-Content -Encoding utf8 (Join-Path $out "$name.json")
    Write-Host "$name guardado em $out"
}
function Wait-Alert([string]$name, [bool]$firing, [int]$timeout=480) {
    $end = (Get-Date).AddSeconds($timeout)
    do {
        $alerts = (Invoke-RestMethod 'http://localhost:9090/api/v1/alerts').data.alerts
        $matches = @($alerts | Where-Object { $_.labels.alertname -eq $name -and $_.state -eq 'firing' })
        $am = (Invoke-RestMethod 'http://localhost:9093/api/v2/alerts')
        $amMatches = @($am | Where-Object { $_.labels.alertname -eq $name })
        if ($firing -and $matches.Count -gt 0 -and $amMatches.Count -gt 0) { return }
        $pending = @($alerts | Where-Object { $_.labels.alertname -eq $name })
        if (!$firing -and $pending.Count -eq 0 -and $amMatches.Count -eq 0) { return }
        Start-Sleep -Seconds 10
    } while ((Get-Date) -lt $end)
    throw "Tempo esgotado: $name firing=$firing"
}
function Vm([string]$vmName,[string]$command) {
    & vagrant ssh $vmName -c $command
    if ($LASTEXITCODE -ne 0) { throw "Falhou comando na VM $vmName" }
}
Push-Location (Join-Path $part2 '../Part1')
try {
    $targets = (Invoke-RestMethod 'http://localhost:9090/api/v1/targets').data.activeTargets
    if (@($targets).Count -ne 6 -or @($targets | Where-Object health -ne 'up').Count) { throw 'É necessário ter os 6 targets UP.' }
    if (@((Invoke-RestMethod 'http://localhost:9090/api/v1/alerts').data.alerts).Count) { throw 'Existem alertas ativos antes do teste.' }
    Save-State '01-normal'
    try {
        Vm 'app' 'sudo systemd-run --unit=ca6-bookstore-recovery --on-active=6m /bin/systemctl start bookstore'
        Vm 'app' 'sudo systemctl stop bookstore'
        Wait-Alert 'ServiceUnavailable' $true
        Save-State '02-bookstore-firing'
        # Mantém uma janela suficiente para investigar o dashboard.
        Start-Sleep -Seconds 30
    } finally {
        Vm 'app' 'sudo systemctl start bookstore'
        Vm 'app' 'sudo systemctl stop ca6-bookstore-recovery.timer'
    }
    Wait-Alert 'ServiceUnavailable' $false
    Save-State '03-bookstore-resolved'
    try {
        # Unidade transitória: termina automaticamente em 6 minutos mesmo se o host for interrompido.
        Vm 'monitoring' 'sudo systemd-run --unit=ca6-cpu-test --property=RuntimeMaxSec=370 /usr/bin/stress-ng --cpu 0 --timeout 360s'
        Wait-Alert 'HighCPUUsage' $true
        Save-State '04-cpu-firing'
        Start-Sleep -Seconds 30
    } finally { Vm 'monitoring' 'sudo systemctl stop ca6-cpu-test' }
    Wait-Alert 'HighCPUUsage' $false
    Save-State '05-cpu-resolved'
    Write-Host 'As duas experiências terminaram com ativação e resolução verificadas.'
} finally { Pop-Location }

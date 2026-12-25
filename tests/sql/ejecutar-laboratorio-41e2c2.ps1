param(
  [string]$PostgresBin = "C:\Program Files\PostgreSQL\17\bin",
  [int]$Port = 55432,
  [switch]$KeepOnFailure,
  [switch]$SoloModoIntegracion
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$expectedGit = "5a9e5d452729f96d637e89270aab316f78a9dfe1"
$database = "urgencias_41e2c2"
$dbUser = "urgencias_41e2c2_owner"
$hostName = "127.0.0.1"
$runId = [Guid]::NewGuid().ToString("N")
$tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$runRoot = Join-Path $tempBase ("app-urgencias-41e2c2-" + $runId)
$dataDir = Join-Path $runRoot "data"
$passwordFile = Join-Path $runRoot "pg-password.txt"
$serverLog = Join-Path $runRoot "postgres.log"
$marker = Join-Path $runRoot ".laboratorio-41e2c2"
$clusterStarted = $false
$completed = $false
$password = ([Guid]::NewGuid().ToString("N") + [Guid]::NewGuid().ToString("N"))

$initdb = Join-Path $PostgresBin "initdb.exe"
$pgctl = Join-Path $PostgresBin "pg_ctl.exe"
$psql = Join-Path $PostgresBin "psql.exe"
$createdb = Join-Path $PostgresBin "createdb.exe"

function Assert-ExitCode([string]$Step) {
  if ($LASTEXITCODE -ne 0) { throw "$Step termino con exit code $LASTEXITCODE" }
}

function Invoke-PsqlFile([string]$File) {
  Write-Host ("SQL: " + [IO.Path]::GetFileName($File))
  & $psql -X -v ON_ERROR_STOP=1 -h $hostName -p $Port -U $dbUser -d $database -f $File
  Assert-ExitCode ("psql " + $File)
}

function Assert-NoReparsePoints([string]$Root) {
  $items = @(Get-Item -LiteralPath $Root) + @(Get-ChildItem -LiteralPath $Root -Force -Recurse)
  foreach ($item in $items) {
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
      throw ("Limpieza detenida: reparse point detectado en " + $item.FullName)
    }
  }
}

function Invoke-ConcurrentCreation(
  [string]$Month,
  [string]$RequestA,
  [string]$EventA,
  [string]$OperationA,
  [string]$PersonA,
  [string]$RequestB,
  [string]$EventB,
  [string]$OperationB,
  [string]$PersonB,
  [int]$ExpectedSuccesses,
  [string]$Label
) {
  $script = Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia.sql"
  $jobCode = {
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,
      $Actor,$MonthValue,$Request,$Event,$Operation,$Person,$OutputFile)
    $env:PGPASSWORD = $Password
    $dateValue = $MonthValue + "-06"
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName `
      -v actor_id=$Actor -v turno=noche -v mes=$MonthValue -v fecha=$dateValue `
      -v revision_esperada=1 -v request_id=$Request -v event_id=$Event `
      -v operation_id=$Operation -v persona_id=$Person -v persona_nombre=$Person `
      -v motivo=falta_sin_aviso -v detalle=race -v sector=REA1 `
      -v retener_segundos=1 -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $outA = Join-Path $runRoot ($Label + "-a.log")
  $outB = Join-Path $runRoot ($Label + "-b.log")
  $actor = "44000000-0000-0000-0000-000000000001"
  $jobA = Start-Job -ScriptBlock $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$actor,$Month,$RequestA,$EventA,$OperationA,$PersonA,$outA
  $jobB = Start-Job -ScriptBlock $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$actor,$Month,$RequestB,$EventB,$OperationB,$PersonB,$outB
  Wait-Job -Job $jobA,$jobB -Timeout 30 | Out-Null
  if ($jobA.State -eq "Running" -or $jobB.State -eq "Running") {
    Stop-Job -Job $jobA,$jobB -ErrorAction SilentlyContinue
    throw "$Label excedio 30 segundos"
  }
  $codes = @((Receive-Job $jobA),(Receive-Job $jobB))
  Remove-Job -Job $jobA,$jobB -Force
  $successes = @($codes | Where-Object { $_ -eq 0 }).Count
  if ($successes -ne $ExpectedSuccesses) {
    Write-Warning ("SALIDA " + $Label + " A:")
    if (Test-Path -LiteralPath $outA) { Get-Content -LiteralPath $outA | Write-Warning }
    Write-Warning ("SALIDA " + $Label + " B:")
    if (Test-Path -LiteralPath $outB) { Get-Content -LiteralPath $outB | Write-Warning }
    throw "$Label esperaba $ExpectedSuccesses exitos y obtuvo $successes. Logs: $outA, $outB"
  }
  Write-Host ("CONCURRENCIA OK: " + $Label + " (" + ($codes -join ",") + ")")
}

function Invoke-ConcurrentOperationId {
  $script=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia.sql"
  $jobCode={
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,
      $MonthValue,$Request,$Event,$Operation,$Person,$OutputFile)
    $env:PGPASSWORD=$Password;$dateValue=$MonthValue+'-06'
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName `
      -v actor_id=44000000-0000-0000-0000-000000000001 -v turno=noche -v mes=$MonthValue `
      -v fecha=$dateValue -v revision_esperada=1 -v request_id=$Request -v event_id=$Event `
      -v operation_id=$Operation -v persona_id=$Person -v persona_nombre=$Person `
      -v motivo=falta_sin_aviso -v detalle=operation-race -v sector=REA1 `
      -v retener_segundos=1 -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $operation='49000000-0000-0000-0000-000000002021'
  $outA=Join-Path $runRoot 'operation-id-a.log';$outB=Join-Path $runRoot 'operation-id-b.log'
  $jobA=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,
    '2027-03','49000000-0000-0000-0000-000000001021','49000000-0000-0000-0000-000000000121',$operation,'operation-a',$outA
  $jobB=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,
    '2027-04','49000000-0000-0000-0000-000000001022','49000000-0000-0000-0000-000000000122',$operation,'operation-b',$outB
  Wait-Job $jobA,$jobB -Timeout 30|Out-Null
  if($jobA.State -eq 'Running' -or $jobB.State -eq 'Running'){
    Stop-Job $jobA,$jobB -ErrorAction SilentlyContinue;throw 'operationId concurrente timeout/deadlock'
  }
  $codes=@((Receive-Job $jobA),(Receive-Job $jobB));Remove-Job $jobA,$jobB -Force
  if(@($codes|Where-Object{$_ -eq 0}).Count -ne 1){
    if(Test-Path $outA){Get-Content $outA|Write-Warning};if(Test-Path $outB){Get-Content $outB|Write-Warning}
    throw "operationId concurrente esperaba un exito: $($codes -join ',')"
  }
  Write-Host "CONCURRENCIA OK: operationId conflictivo entre filas independientes ($($codes -join ','))"
}

function Invoke-ActivationRace {
  $writer = Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-activacion-escritor.sql"
  $activation = Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-activacion.sql"
  $jobCode = {
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,$OutputFile)
    $env:PGPASSWORD=$Password
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $outA=Join-Path $runRoot "activacion-writer.log"
  $outB=Join-Path $runRoot "activacion-switch.log"
  $jobA=Start-Job -ScriptBlock $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$writer,$outA
  Start-Sleep -Milliseconds 400
  $started=[DateTime]::UtcNow
  $jobB=Start-Job -ScriptBlock $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$activation,$outB
  Wait-Job -Job $jobA,$jobB -Timeout 30 | Out-Null
  $elapsed=([DateTime]::UtcNow-$started).TotalMilliseconds
  if($jobA.State -eq 'Running' -or $jobB.State -eq 'Running'){
    Stop-Job -Job $jobA,$jobB -ErrorAction SilentlyContinue
    throw 'Carrera de activacion excedio 30 segundos'
  }
  $codes=@((Receive-Job $jobA),(Receive-Job $jobB)); Remove-Job $jobA,$jobB -Force
  if(@($codes|Where-Object{$_ -eq 0}).Count -ne 2 -or $elapsed -lt 1000){
    if(Test-Path $outA){Get-Content $outA|Write-Warning};if(Test-Path $outB){Get-Content $outB|Write-Warning}
    throw "Drenaje de activacion invalido: codes=$($codes -join ',') elapsedMs=$elapsed"
  }
  Write-Host "CONCURRENCIA OK: activacion drena escritor antiguo (${elapsed}ms)"
}

function Invoke-ConcurrentBatch(
  [string[]]$ArgsA,[string[]]$ArgsB,[int]$ExpectedSuccesses,[string]$Label
) {
  $script=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia-lote.sql"
  $jobCode={
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,$Arguments,$OutputFile)
    $env:PGPASSWORD=$Password
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName `
      @Arguments -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $outA=Join-Path $runRoot ($Label+'-a.log');$outB=Join-Path $runRoot ($Label+'-b.log')
  $jobA=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$ArgsA,$outA
  $jobB=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$ArgsB,$outB
  Wait-Job $jobA,$jobB -Timeout 30|Out-Null
  if($jobA.State -eq 'Running' -or $jobB.State -eq 'Running'){
    Stop-Job $jobA,$jobB -ErrorAction SilentlyContinue;throw "$Label timeout/deadlock"
  }
  $codes=@((Receive-Job $jobA),(Receive-Job $jobB));Remove-Job $jobA,$jobB -Force
  $successes=@($codes|Where-Object{$_ -eq 0}).Count
  if($successes -ne $ExpectedSuccesses){
    if(Test-Path $outA){Get-Content $outA|Write-Warning};if(Test-Path $outB){Get-Content $outB|Write-Warning}
    throw "$Label esperaba $ExpectedSuccesses exitos y obtuvo $successes ($($codes -join ','))"
  }
  Write-Host "CONCURRENCIA OK: $Label ($($codes -join ','))"
}

function Invoke-PauseRace {
  $mutation=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia-mutacion.sql"
  $pause=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-pausa.sql"
  $jobCode={
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,$Arguments,$OutputFile)
    $env:PGPASSWORD=$Password
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName `
      @Arguments -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $args=@('-v','actor_id=44000000-0000-0000-0000-000000000001','-v','turno=noche',
    '-v','mes=2027-05','-v','fecha=2027-05-06','-v','tipo=corregir',
    '-v','request_id=48000000-0000-0000-0000-000000001002',
    '-v','event_id=48000000-0000-0000-0000-000000000101',
    '-v','operation_id=48000000-0000-0000-0000-000000002002',
    '-v','revision_mensual=2','-v','revision_evento=1','-v','detalle=corregir','-v','retener_segundos=2')
  $outA=Join-Path $runRoot 'pausa-operacion.log';$outB=Join-Path $runRoot 'pausa-switch.log'
  $jobA=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$mutation,$args,$outA
  Start-Sleep -Milliseconds 400
  $started=[DateTime]::UtcNow
  $jobB=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$pause,@(),$outB
  Wait-Job $jobA,$jobB -Timeout 30|Out-Null
  $elapsed=([DateTime]::UtcNow-$started).TotalMilliseconds
  if($jobA.State -eq 'Running' -or $jobB.State -eq 'Running'){
    Stop-Job $jobA,$jobB -ErrorAction SilentlyContinue;throw 'pausa concurrente timeout/deadlock'
  }
  $codes=@((Receive-Job $jobA),(Receive-Job $jobB));Remove-Job $jobA,$jobB -Force
  if(@($codes|Where-Object{$_ -eq 0}).Count -ne 2 -or $elapsed -lt 1000){
    if(Test-Path $outA){Get-Content $outA|Write-Warning};if(Test-Path $outB){Get-Content $outB|Write-Warning}
    throw "Pausa no dreno operacion: codes=$($codes -join ',') elapsedMs=$elapsed"
  }
  Write-Host "CONCURRENCIA OK: pausa drena operacion (${elapsed}ms)"
  $retryArgs=@($args)
  $retryArgs[$retryArgs.Count-1]='retener_segundos=0'
  & $psql -X -v ON_ERROR_STOP=1 -h $hostName -p $Port -U $dbUser -d $database `
    @retryArgs -f $mutation
  Assert-ExitCode 'retry exacto durante pausa'
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-pausa-verificacion.sql")
  & $psql -X -v ON_ERROR_STOP=1 -h $hostName -p $Port -U $dbUser -d $database `
    -c "update private.configuracion_integracion_no_disponibles set modo='activa' where singleton"
  Assert-ExitCode 'reactivacion posterior a pausa'
}

function Invoke-SingleCreation([string]$Month,[string]$Request,[string]$Event,[string]$Operation,[string]$Person){
  $script=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia.sql"
  $dateValue=$Month+"-06"
  & $psql -X -v ON_ERROR_STOP=1 -h $hostName -p $Port -U $dbUser -d $database `
    -v actor_id=44000000-0000-0000-0000-000000000001 -v turno=noche -v mes=$Month -v fecha=$dateValue `
    -v revision_esperada=1 -v request_id=$Request -v event_id=$Event -v operation_id=$Operation `
    -v persona_id=$Person -v persona_nombre=$Person -v motivo=falta_sin_aviso -v detalle=inicial `
    -v sector=REA1 -v retener_segundos=0 -f $script
  Assert-ExitCode "creacion fixture concurrente $Month"
}

function Invoke-ConcurrentMutation(
  [string]$Month,[string]$Event,[string]$TypeA,[string]$RequestA,[string]$OperationA,
  [string]$TypeB,[string]$RequestB,[string]$OperationB,[string]$Label
){
  $script=Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia-mutacion.sql"
  $jobCode={
    param($Exe,$Password,$HostName,$PortNumber,$UserName,$DatabaseName,$SqlFile,
      $MonthValue,$EventValue,$TypeValue,$RequestValue,$OperationValue,$OutputFile)
    $env:PGPASSWORD=$Password;$dateValue=$MonthValue+"-06"
    & $Exe -X -v ON_ERROR_STOP=1 -h $HostName -p $PortNumber -U $UserName -d $DatabaseName `
      -v actor_id=44000000-0000-0000-0000-000000000001 -v turno=noche -v mes=$MonthValue `
      -v fecha=$dateValue -v tipo=$TypeValue -v request_id=$RequestValue -v event_id=$EventValue `
      -v operation_id=$OperationValue -v revision_mensual=2 -v revision_evento=1 `
      -v detalle=$TypeValue -v retener_segundos=1 -f $SqlFile *> $OutputFile
    return $LASTEXITCODE
  }
  $outA=Join-Path $runRoot ($Label+'-a.log');$outB=Join-Path $runRoot ($Label+'-b.log')
  $jobA=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$Month,$Event,$TypeA,$RequestA,$OperationA,$outA
  $jobB=Start-Job $jobCode -ArgumentList $psql,$password,$hostName,$Port,$dbUser,$database,$script,$Month,$Event,$TypeB,$RequestB,$OperationB,$outB
  Wait-Job $jobA,$jobB -Timeout 30|Out-Null
  if($jobA.State -eq 'Running' -or $jobB.State -eq 'Running'){Stop-Job $jobA,$jobB -ErrorAction SilentlyContinue;throw "$Label timeout"}
  $codes=@((Receive-Job $jobA),(Receive-Job $jobB));Remove-Job $jobA,$jobB -Force
  if(@($codes|Where-Object{$_ -eq 0}).Count -ne 1){
    if(Test-Path $outA){Get-Content $outA|Write-Warning};if(Test-Path $outB){Get-Content $outB|Write-Warning}
    throw "$Label esperaba un exito: $($codes -join ',')"
  }
  Write-Host "CONCURRENCIA OK: $Label ($($codes -join ','))"
}

try {
  Set-Location $repoRoot
  foreach ($exe in @($initdb,$pgctl,$psql,$createdb)) {
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "No existe $exe" }
  }
  if ($Port -ne 55432) { throw "Este runner esta limitado al puerto autorizado 55432" }
  if ((git rev-parse HEAD).Trim() -ne $expectedGit) { throw "HEAD no coincide con la base autorizada" }
  if ((git rev-parse origin/main).Trim() -ne $expectedGit) { throw "origin/main no coincide con la base autorizada" }
  if (Test-Path -LiteralPath $runRoot) { throw "La ruta temporal ya existe: $runRoot" }
  if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
    throw "El puerto $Port ya esta ocupado"
  }
  $hashFiles=@(
    'supabase\migrations\20261206120000_integrar_no_disponibles_transaccional.sql',
    'supabase\migrations\20261225120000_consultar_modo_integracion_no_disponibles.sql',
    'tests\sql\eventos-no-disponibles-integracion-activacion-escritor.sql',
    'tests\sql\eventos-no-disponibles-integracion-activacion.sql',
    'tests\sql\eventos-no-disponibles-integracion-bootstrap-dependencias.sql',
    'tests\sql\eventos-no-disponibles-integracion-bypass-lotes.sql',
    'tests\sql\eventos-no-disponibles-integracion-coberturas.sql',
    'tests\sql\eventos-no-disponibles-integracion-concurrencia-lote.sql',
    'tests\sql\eventos-no-disponibles-integracion-concurrencia-mutacion.sql',
    'tests\sql\eventos-no-disponibles-integracion-concurrencia-setup.sql',
    'tests\sql\eventos-no-disponibles-integracion-concurrencia-verificacion.sql',
    'tests\sql\eventos-no-disponibles-integracion-concurrencia.sql',
    'tests\sql\eventos-no-disponibles-integracion-funcional.sql',
    'tests\sql\eventos-no-disponibles-integracion-pausa.sql',
    'tests\sql\eventos-no-disponibles-integracion-pausa-verificacion.sql',
    'tests\sql\eventos-no-disponibles-integracion-seguridad.sql',
    'tests\sql\eventos-no-disponibles-integracion-validaciones-cierre.sql',
    'tests\sql\modo-integracion-no-disponibles-seguridad.sql',
    'tests\sql\ejecutar-laboratorio-41e2c2.ps1')
  foreach($relative in $hashFiles){
    $hash=(Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $repoRoot $relative)).Hash
    Write-Host "HASH_BEFORE|$relative|$hash"
  }

  New-Item -ItemType Directory -Path $runRoot | Out-Null
  New-Item -ItemType File -Path $marker | Out-Null
  [IO.File]::WriteAllText($passwordFile, $password, [Text.Encoding]::ASCII)

  & $initdb -D $dataDir -U $dbUser --auth-host=scram-sha-256 --auth-local=scram-sha-256 `
    --pwfile=$passwordFile --encoding=UTF8 --no-locale
  Assert-ExitCode "initdb"
  Add-Content -LiteralPath (Join-Path $dataDir "postgresql.conf") -Value @(
    "listen_addresses = '127.0.0.1'",
    "port = 55432",
    "password_encryption = 'scram-sha-256'",
    "max_connections = 30",
    "lock_timeout = '10s'",
    "statement_timeout = '30s'",
    "deadlock_timeout = '200ms'"
  )
  $env:PGPASSWORD = $password
  & $pgctl -D $dataDir -l $serverLog -w start
  Assert-ExitCode "pg_ctl start"
  $clusterStarted = $true

  $identity = (& $psql -X -At -h $hostName -p $Port -U $dbUser -d postgres `
    -c "select current_database()||'|'||inet_server_addr()||'|'||inet_server_port()||'|'||current_setting('data_directory')||'|'||version()")
  Assert-ExitCode "verificacion de identidad"
  $identityLine = (($identity | Select-Object -Last 1).ToString()).Trim()
  $parts = $identityLine -split '\|',5
  $actualDataDir = if ($parts.Count -ge 4) {
    [IO.Path]::GetFullPath(($parts[3] -replace '/', '\'))
  } else { "" }
  $expectedDataDir = [IO.Path]::GetFullPath($dataDir)
  if ($parts.Count -ne 5 -or $parts[0].Trim() -ne "postgres" `
      -or $parts[1].Trim() -notin @("127.0.0.1", "127.0.0.1/32") `
      -or [int]$parts[2].Trim() -ne $Port `
      -or $actualDataDir.TrimEnd('\') -ne $expectedDataDir.TrimEnd('\')) {
    throw ("La identidad del servidor temporal no coincide. Observada=" +
      $identityLine + "; dataEsperada=" + $expectedDataDir)
  }
  Write-Host ("SERVIDOR_VERIFICADO=" + $parts[0] + "|" + $parts[1] + "|" + $parts[2] + "|" + $parts[3])

  & $createdb -h $hostName -p $Port -U $dbUser $database
  Assert-ExitCode "createdb"
  foreach ($relative in @(
    "tests\sql\eventos-no-disponibles-bootstrap-laboratorio.sql",
    "supabase\migrations\20260718_crear_estado_por_turno_mes.sql",
    "supabase\migrations\20260720_crear_perfiles_usuario.sql",
    "tests\sql\eventos-no-disponibles-integracion-bootstrap-dependencias.sql",
    "supabase\migrations\20260721_proteger_estados_por_roles.sql",
    "supabase\migrations\20260723_agregar_concurrencia_estado_turno_mes.sql",
    "supabase\migrations\20260724_crear_historial_estado_turno_mes.sql",
    "supabase\migrations\20260725_agregar_consulta_y_restauracion_historial.sql",
    "supabase\migrations\20261204120000_crear_eventos_historicos_no_disponibles.sql",
    "supabase\migrations\20261206120000_integrar_no_disponibles_transaccional.sql",
    "supabase\migrations\20261225120000_consultar_modo_integracion_no_disponibles.sql"
  )) { Invoke-PsqlFile (Join-Path $repoRoot $relative) }

  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\modo-integracion-no-disponibles-seguridad.sql")

  if ($SoloModoIntegracion) {
    Write-Host "LABORATORIO_41E2C3B1_MODO_OK"
    $completed = $true
    return
  }

  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-funcional.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-seguridad.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-funcional.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-seguridad.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-coberturas.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-bypass-lotes.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia-setup.sql")

  Invoke-ActivationRace

  Invoke-ConcurrentCreation "2026-01" `
    "44000000-0000-0000-0000-000000001001" "44000000-0000-0000-0000-000000010001" "44000000-0000-0000-0000-000000020001" "persona-race-a" `
    "44000000-0000-0000-0000-000000001001" "44000000-0000-0000-0000-000000010001" "44000000-0000-0000-0000-000000020001" "persona-race-a" 2 "retry-identico"
  Invoke-ConcurrentCreation "2026-02" `
    "44000000-0000-0000-0000-000000001002" "44000000-0000-0000-0000-000000010002" "44000000-0000-0000-0000-000000020002" "persona-race-a" `
    "44000000-0000-0000-0000-000000001002" "44000000-0000-0000-0000-000000010003" "44000000-0000-0000-0000-000000020003" "persona-race-b" 1 "request-conflictivo"
  Invoke-ConcurrentCreation "2026-03" `
    "44000000-0000-0000-0000-000000001003" "44000000-0000-0000-0000-000000010004" "44000000-0000-0000-0000-000000020004" "persona-race-a" `
    "44000000-0000-0000-0000-000000001004" "44000000-0000-0000-0000-000000010005" "44000000-0000-0000-0000-000000020005" "persona-race-b" 1 "revision-mensual"
  Invoke-SingleCreation "2026-04" "44000000-0000-0000-0000-000000001010" "44000000-0000-0000-0000-000000010010" "44000000-0000-0000-0000-000000020010" "persona-race-a"
  Invoke-ConcurrentMutation "2026-04" "44000000-0000-0000-0000-000000010010" `
    "corregir" "44000000-0000-0000-0000-000000001011" "44000000-0000-0000-0000-000000020011" `
    "corregir" "44000000-0000-0000-0000-000000001012" "44000000-0000-0000-0000-000000020012" "dos-correcciones"
  Invoke-SingleCreation "2026-05" "44000000-0000-0000-0000-000000001020" "44000000-0000-0000-0000-000000010020" "44000000-0000-0000-0000-000000020020" "persona-race-a"
  Invoke-ConcurrentMutation "2026-05" "44000000-0000-0000-0000-000000010020" `
    "corregir" "44000000-0000-0000-0000-000000001021" "44000000-0000-0000-0000-000000020021" `
    "anular" "44000000-0000-0000-0000-000000001022" "44000000-0000-0000-0000-000000020022" "correccion-vs-anulacion"

  # A: dos lotes sobre las mismas filas, con orden de entrada inverso.
  $common=@('-v','actor_id=44000000-0000-0000-0000-000000000001','-v','mes_a=2026-10',
    '-v','mes_b=2026-11','-v','fecha_a=2026-10-06','-v','fecha_b=2026-11-06','-v','retener_segundos=1')
  $a=$common+@('-v','request_id=49000000-0000-0000-0000-000000001001',
    '-v','event_a=49000000-0000-0000-0000-000000000101','-v','event_b=49000000-0000-0000-0000-000000000102',
    '-v','operation_a=49000000-0000-0000-0000-000000002001','-v','operation_b=49000000-0000-0000-0000-000000002002',
    '-v','person_a=inversa-a1','-v','person_b=inversa-a2','-v','label=inversa-a','-v','reverse=0')
  $b=$common+@('-v','request_id=49000000-0000-0000-0000-000000001002',
    '-v','event_a=49000000-0000-0000-0000-000000000103','-v','event_b=49000000-0000-0000-0000-000000000104',
    '-v','operation_a=49000000-0000-0000-0000-000000002003','-v','operation_b=49000000-0000-0000-0000-000000002004',
    '-v','person_a=inversa-b1','-v','person_b=inversa-b2','-v','label=inversa-b','-v','reverse=1')
  Invoke-ConcurrentBatch $a $b 1 'lotes-orden-inverso'

  # B: lotes parcialmente coincidentes (fila 2027-01) y operationId compartido.
  $a=@('-v','actor_id=44000000-0000-0000-0000-000000000001','-v','mes_a=2026-12','-v','mes_b=2027-01',
    '-v','fecha_a=2026-12-06','-v','fecha_b=2027-01-06','-v','request_id=49000000-0000-0000-0000-000000001011',
    '-v','event_a=49000000-0000-0000-0000-000000000111','-v','event_b=49000000-0000-0000-0000-000000000112',
    '-v','operation_a=49000000-0000-0000-0000-000000002011','-v','operation_b=49000000-0000-0000-0000-000000002099',
    '-v','person_a=parcial-a1','-v','person_b=parcial-a2','-v','label=parcial-a','-v','reverse=0','-v','retener_segundos=1')
  $b=@('-v','actor_id=44000000-0000-0000-0000-000000000001','-v','mes_a=2027-01','-v','mes_b=2027-02',
    '-v','fecha_a=2027-01-06','-v','fecha_b=2027-02-06','-v','request_id=49000000-0000-0000-0000-000000001012',
    '-v','event_a=49000000-0000-0000-0000-000000000113','-v','event_b=49000000-0000-0000-0000-000000000114',
    '-v','operation_a=49000000-0000-0000-0000-000000002099','-v','operation_b=49000000-0000-0000-0000-000000002014',
    '-v','person_a=parcial-b1','-v','person_b=parcial-b2','-v','label=parcial-b','-v','reverse=1','-v','retener_segundos=1')
  Invoke-ConcurrentBatch $a $b 1 'lotes-parcialmente-coincidentes'

  # G: reutilizacion concurrente de operationId sin compartir fila mensual.
  Invoke-ConcurrentOperationId

  # C: operacion confirmada antes que pausa; pausa espera el writer y luego bloquea nuevas.
  Invoke-SingleCreation "2027-05" "48000000-0000-0000-0000-000000001001" `
    "48000000-0000-0000-0000-000000000101" "48000000-0000-0000-0000-000000002001" "persona-race-a"
  Invoke-PauseRace

  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-validaciones-cierre.sql")
  Invoke-PsqlFile (Join-Path $repoRoot "tests\sql\eventos-no-disponibles-integracion-concurrencia-verificacion.sql")

  $orphans = & $psql -X -At -h $hostName -p $Port -U $dbUser -d $database -c @"
select
  (select count(*) from public.eventos_no_disponibles e where not exists
    (select 1 from public.eventos_no_disponibles_revisiones r
      where r.event_id=e.event_id and r.revision=e.revision_actual))
  +
  (select count(*) from public.eventos_no_disponibles_revisiones r where not exists
    (select 1 from public.eventos_no_disponibles e where e.event_id=r.event_id))
  +
  (select count(*) from private.contextos_integracion_no_disponibles);
"@
  Assert-ExitCode "verificacion final"
  if ([int]$orphans -ne 0) { throw "Verificacion final encontro huerfanos o contextos residuales: $orphans" }
  foreach($relative in $hashFiles){
    $hash=(Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $repoRoot $relative)).Hash
    Write-Host "HASH_AFTER|$relative|$hash"
  }
  Write-Host "LABORATORIO_41E2C2_OK"
  $completed = $true
}
finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  if ($clusterStarted) {
    & $pgctl -D $dataDir -m fast -w stop
    if ($LASTEXITCODE -ne 0) {
      Write-Warning "No se pudo detener el cluster; se conserva $runRoot"
      $KeepOnFailure = $true
    }
  }
  if (Test-Path -LiteralPath $runRoot) {
    if ((Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)) {
      Write-Warning "El puerto sigue ocupado; se conserva $runRoot"
      $KeepOnFailure = $true
    }
    if (-not $completed -and $KeepOnFailure) {
      Write-Warning "Laboratorio conservado para diagnostico: $runRoot"
    } else {
      try {
        $resolvedRoot = (Resolve-Path -LiteralPath $runRoot).Path
        if (-not $resolvedRoot.StartsWith($tempBase, [StringComparison]::OrdinalIgnoreCase) `
            -or -not (Test-Path -LiteralPath $marker -PathType Leaf)) {
          throw "La ruta no cumple las condiciones de limpieza segura"
        }
        Assert-NoReparsePoints $resolvedRoot
        Remove-Item -LiteralPath $passwordFile -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $resolvedRoot -Recurse -Force
        Write-Host ("LABORATORIO_ELIMINADO=" + $resolvedRoot)
      } catch {
        Write-Warning ("Limpieza detenida; laboratorio conservado: " + $runRoot + ". " + $_.Exception.Message)
      }
    }
  }
}

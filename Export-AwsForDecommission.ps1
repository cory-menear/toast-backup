<#
.SYNOPSIS
  Exports code and configuration from one AWS account/region into a folder
  laid out for a Git repository, ahead of decommissioning.

.DESCRIPTION
  Covers: Lambda (code + config + layers + IAM roles), Amazon Connect
  (contact flows, modules, queues, routing profiles, hours, prompts incl. audio,
  quick connects, security profiles, views, rules, task templates, approved
  origins, phone numbers, integrations, agent workspace apps), Lex V2 bots
  (full LexJson export), DynamoDB schemas (optional data), CloudFormation/CDK
  templates, API Gateway (OpenAPI exports), Step Functions, EventBridge rules
  and schedules, S3 buckets you name (chat client sites, etc.), CloudFront,
  Amplify, Amazon Q in Connect, Bedrock agents/KBs/prompts, Customer Profiles,
  plus a general inventory.

  Anything that may hold secrets or customer data (Lambda environment
  variables, DynamoDB items, Connect users, secret/parameter names) goes to
  <OutputPath>\_local-only\, which the generated .gitignore excludes.

.REQUIREMENTS
  AWS CLI v2 on PATH, credentials with read access. PowerShell 7 recommended
  (Windows PowerShell 5.1 works).

.EXAMPLE
  .\Export-AwsForDecommission.ps1 -Region us-east-1 -AwsProfile client-prod `
      -OutputPath C:\repos\client-aws-archive

.EXAMPLE
  # Only Connect instance abc..., only Lambdas starting with "zapnet", and
  # sync the S3 bucket that hosts the chat client
  .\Export-AwsForDecommission.ps1 -Region us-east-1 -ConnectInstanceId 1234-abcd `
      -LambdaNameFilter 'zapnet*' -S3Bucket my-chat-widget-site
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Region,
    [string]$AwsProfile,
    [string]$OutputPath = (Join-Path (Get-Location) 'aws-export'),
    [string[]]$ConnectInstanceId,
    [string]$LambdaNameFilter = '*',
    [string[]]$S3Bucket,
    [switch]$IncludeDynamoData,
    [ValidateSet('Inventory', 'Lambda', 'Connect', 'Lex', 'DynamoDB', 'CloudFormation', 'ApiGateway',
        'StepFunctions', 'EventBridge', 'S3', 'CloudFront', 'Amplify', 'QConnect', 'Bedrock', 'CustomerProfiles')]
    [string[]]$Sections = @('Inventory', 'Lambda', 'Connect', 'Lex', 'DynamoDB', 'CloudFormation', 'ApiGateway',
        'StepFunctions', 'EventBridge', 'S3', 'CloudFront', 'Amplify', 'QConnect', 'Bedrock', 'CustomerProfiles')
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$env:AWS_PAGER = ''
$env:AWS_RETRY_MODE = 'adaptive'   # Connect APIs throttle hard; let the CLI back off
$env:AWS_MAX_ATTEMPTS = '10'

$script:CommonArgs = @('--region', $Region, '--output', 'json')
if ($AwsProfile) { $script:CommonArgs += @('--profile', $AwsProfile) }
$script:Warnings = New-Object System.Collections.Generic.List[string]
$script:Summary = [ordered]@{}
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# ----------------------------------------------------------------- helpers --

function Join-Parts {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Parts)
    return [System.IO.Path]::Combine([string[]]$Parts)
}

function Get-SafeName {
    param([string]$Name, [string]$Fallback = 'unnamed')
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = $Fallback }
    $s = ($Name -replace '[\\/:*?"<>|\s]+', '_').Trim('_', '.')
    if (-not $s) { $s = 'unnamed' }
    if ($s.Length -gt 120) { $s = $s.Substring(0, 120) }
    return $s
}

function Write-TextFile {
    param([string]$Path, [string]$Text)
    $dir = Split-Path -Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

function Add-Count {
    param([string]$Key, [int]$By = 1)
    if (-not $script:Summary.Contains($Key)) { $script:Summary[$Key] = 0 }
    $script:Summary[$Key] += $By
}

function Add-Warning {
    param([string]$Message)
    $script:Warnings.Add($Message)
    Write-Warning $Message
}

# Runs the AWS CLI; returns stdout text, or $null on failure.
function Invoke-Aws {
    param([Parameter(Mandatory = $true)][string[]]$Arguments, [switch]$Quiet)
    $allArgs = @($Arguments) + $script:CommonArgs
    $result = & aws @allArgs 2>&1
    $code = $LASTEXITCODE
    $stdout = (@($result) | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    if ($code -ne 0) {
        if (-not $Quiet) {
            $stderr = (@($result) | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } |
                ForEach-Object { $_.ToString() }) -join ' '
            Add-Warning ("aws {0} => {1}" -f ($Arguments -join ' '), $stderr.Trim())
        }
        return $null
    }
    return $stdout
}

function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Arguments, [switch]$Quiet)
    $raw = Invoke-Aws -Arguments $Arguments -Quiet:$Quiet
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    try { return ($raw | ConvertFrom-Json) } catch { Add-Warning "Could not parse JSON from: aws $($Arguments -join ' ')"; return $null }
}

# Runs the CLI, writes the raw JSON response to $Path, returns the parsed object.
function Save-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Arguments, [Parameter(Mandatory = $true)][string]$Path, [switch]$Quiet)
    $raw = Invoke-Aws -Arguments $Arguments -Quiet:$Quiet
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    Write-TextFile -Path $Path -Text $raw
    try { return ($raw | ConvertFrom-Json) } catch { return $null }
}

function Save-Url {
    param([string]$Url, [string]$Path)
    if (-not $Url) { return $false }
    $dir = Split-Path -Path $Path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing -ErrorAction Stop
        return $true
    } catch {
        Add-Warning "Download failed for $Path : $($_.Exception.Message)"
        return $false
    }
}

function Expand-Zip {
    param([string]$ZipPath, [string]$Destination, [switch]$RemoveZip)
    try {
        Expand-Archive -Path $ZipPath -DestinationPath $Destination -Force -ErrorAction Stop
        if ($RemoveZip) { Remove-Item $ZipPath -Force }
    } catch {
        Add-Warning "Could not unzip $ZipPath (zip kept): $($_.Exception.Message)"
    }
}

function Test-Section { param([string]$Name) return ($Sections -contains $Name) }

function Write-Section { param([string]$Name) Write-Host ""; Write-Host "=== $Name ===" -ForegroundColor Cyan }

# ------------------------------------------------------------------- start --

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    throw 'AWS CLI (aws) was not found on PATH. Install AWS CLI v2 first.'
}

$identity = Invoke-AwsJson @('sts', 'get-caller-identity')
if (-not $identity) { throw 'Could not call sts get-caller-identity. Check your credentials / -AwsProfile.' }
$accountId = $identity.Account
Write-Host "Account $accountId, region $Region, as $($identity.Arn)" -ForegroundColor Green

$out = (New-Item -ItemType Directory -Force -Path $OutputPath).FullName
$localOnly = Join-Parts $out '_local-only'
Write-Host "Writing to $out"

$roleArns = @{}    # IAM roles referenced by exported resources
$layerArns = @{}   # Lambda layers referenced by exported functions

# --------------------------------------------------------------- inventory --

if (Test-Section 'Inventory') {
    Write-Section 'Inventory'
    $inv = Join-Parts $out 'inventory'
    Save-AwsJson @('resourcegroupstaggingapi', 'get-resources') (Join-Parts $inv 'tagged-resources.json') | Out-Null
    Save-AwsJson @('s3api', 'list-buckets') (Join-Parts $inv 's3-buckets.json') | Out-Null
    Save-AwsJson @('sns', 'list-topics') (Join-Parts $inv 'sns-topics.json') | Out-Null
    Save-AwsJson @('sqs', 'list-queues') (Join-Parts $inv 'sqs-queues.json') -Quiet | Out-Null
    Save-AwsJson @('kinesis', 'list-streams') (Join-Parts $inv 'kinesis-streams.json') | Out-Null
    Save-AwsJson @('logs', 'describe-log-groups') (Join-Parts $inv 'log-groups.json') | Out-Null
    Save-AwsJson @('ecr', 'describe-repositories') (Join-Parts $inv 'ecr-repositories.json') | Out-Null
    # Names/metadata only, never values -- still kept out of Git
    Save-AwsJson @('secretsmanager', 'list-secrets') (Join-Parts $localOnly 'inventory' 'secrets-names.json') | Out-Null
    Save-AwsJson @('ssm', 'describe-parameters') (Join-Parts $localOnly 'inventory' 'ssm-parameter-names.json') | Out-Null
    Add-Count 'Inventory files'
}

# ------------------------------------------------------------------ lambda --

if (Test-Section 'Lambda') {
    Write-Section 'Lambda'
    $fnList = Invoke-AwsJson @('lambda', 'list-functions')
    $functions = @($fnList.Functions | Where-Object { $_ -and $_.FunctionName -like $LambdaNameFilter })
    Write-Host "$($functions.Count) function(s) match '$LambdaNameFilter'"

    foreach ($fn in $functions) {
        $name = $fn.FunctionName
        Write-Host "  $name"
        $dir = Join-Parts $out 'lambda' $name
        $full = Invoke-AwsJson @('lambda', 'get-function', '--function-name', $name)
        if (-not $full) { continue }
        $cfg = $full.Configuration

        # Environment variables -> _local-only; redacted copy in the repo
        if ($cfg.Environment -and $cfg.Environment.Variables) {
            Write-TextFile (Join-Parts $localOnly 'lambda' $name 'environment.json') ($cfg.Environment.Variables | ConvertTo-Json -Depth 10)
            $redacted = [ordered]@{}
            foreach ($p in $cfg.Environment.Variables.PSObject.Properties) { $redacted[$p.Name] = '<redacted: see _local-only>' }
            $cfg.Environment.Variables = [pscustomobject]$redacted
        }
        Write-TextFile (Join-Parts $dir 'configuration.json') ($cfg | ConvertTo-Json -Depth 20)
        if ($full.Tags) { Write-TextFile (Join-Parts $dir 'tags.json') ($full.Tags | ConvertTo-Json -Depth 5) }

        if ($cfg.PackageType -eq 'Image') {
            Write-TextFile (Join-Parts $dir 'IMAGE_URI.txt') ([string]$full.Code.ImageUri)
            Add-Warning "$name is a container-image Lambda; code lives in ECR ($($full.Code.ImageUri)), pull it with docker."
        } else {
            $zip = Join-Parts $dir 'code.zip'
            if (Save-Url $full.Code.Location $zip) { Expand-Zip $zip (Join-Parts $dir 'src') -RemoveZip }
        }

        Save-AwsJson @('lambda', 'get-policy', '--function-name', $name) (Join-Parts $dir 'resource-policy.json') -Quiet | Out-Null
        Save-AwsJson @('lambda', 'list-aliases', '--function-name', $name) (Join-Parts $dir 'aliases.json') | Out-Null
        Save-AwsJson @('lambda', 'list-event-source-mappings', '--function-name', $name) (Join-Parts $dir 'event-source-mappings.json') | Out-Null
        Save-AwsJson @('lambda', 'get-function-url-config', '--function-name', $name) (Join-Parts $dir 'function-url.json') -Quiet | Out-Null
        Save-AwsJson @('lambda', 'get-function-event-invoke-config', '--function-name', $name) (Join-Parts $dir 'event-invoke-config.json') -Quiet | Out-Null

        if ($cfg.Role) { $roleArns[$cfg.Role] = $true }
        foreach ($l in @($cfg.Layers)) { if ($l -and $l.Arn) { $layerArns[$l.Arn] = $true } }
        Add-Count 'Lambda functions'
    }

    foreach ($arn in @($layerArns.Keys)) {
        $parts = $arn -split ':'
        $lname = Get-SafeName ("{0}_v{1}" -f $parts[-2], $parts[-1])
        Write-Host "  layer $lname"
        $ldir = Join-Parts $out 'lambda-layers' $lname
        $lv = Save-AwsJson @('lambda', 'get-layer-version-by-arn', '--arn', $arn) (Join-Parts $ldir 'layer-version.json')
        if ($lv -and $lv.Content.Location) {
            $zip = Join-Parts $ldir 'layer.zip'
            if (Save-Url $lv.Content.Location $zip) { Expand-Zip $zip (Join-Parts $ldir 'content') -RemoveZip }
            Add-Count 'Lambda layers'
        }
    }
}

# ----------------------------------------------------------------- connect --

if (Test-Section 'Connect') {
    Write-Section 'Amazon Connect'
    $instList = Invoke-AwsJson @('connect', 'list-instances')
    $instances = @($instList.InstanceSummaryList | Where-Object { $_ })
    if ($ConnectInstanceId) { $instances = @($instances | Where-Object { $ConnectInstanceId -contains $_.Id }) }
    Write-Host "$($instances.Count) instance(s)"

    # List + describe pairs exported for each instance
    $collections = @(
        @{ Folder = 'contact-flows'; List = 'list-contact-flows'; Prop = 'ContactFlowSummaryList'; Describe = 'describe-contact-flow'; IdParam = '--contact-flow-id'; IdField = 'Id'; NameField = 'Name'; Content = @('ContactFlow', 'Content') },
        @{ Folder = 'flow-modules'; List = 'list-contact-flow-modules'; Prop = 'ContactFlowModulesSummaryList'; Describe = 'describe-contact-flow-module'; IdParam = '--contact-flow-module-id'; IdField = 'Id'; NameField = 'Name'; Content = @('ContactFlowModule', 'Content') },
        @{ Folder = 'queues'; List = 'list-queues'; ListExtra = @('--queue-types', 'STANDARD'); Prop = 'QueueSummaryList'; Describe = 'describe-queue'; IdParam = '--queue-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'routing-profiles'; List = 'list-routing-profiles'; Prop = 'RoutingProfileSummaryList'; Describe = 'describe-routing-profile'; IdParam = '--routing-profile-id'; IdField = 'Id'; NameField = 'Name'; Extra = 'routing-profile-queues' },
        @{ Folder = 'hours-of-operation'; List = 'list-hours-of-operations'; Prop = 'HoursOfOperationSummaryList'; Describe = 'describe-hours-of-operation'; IdParam = '--hours-of-operation-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'quick-connects'; List = 'list-quick-connects'; Prop = 'QuickConnectSummaryList'; Describe = 'describe-quick-connect'; IdParam = '--quick-connect-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'prompts'; List = 'list-prompts'; Prop = 'PromptSummaryList'; Describe = 'describe-prompt'; IdParam = '--prompt-id'; IdField = 'Id'; NameField = 'Name'; Extra = 'prompt-audio' },
        @{ Folder = 'security-profiles'; List = 'list-security-profiles'; Prop = 'SecurityProfileSummaryList'; Describe = 'describe-security-profile'; IdParam = '--security-profile-id'; IdField = 'Id'; NameField = 'Name'; Extra = 'security-profile-permissions' },
        @{ Folder = 'agent-statuses'; List = 'list-agent-statuses'; Prop = 'AgentStatusSummaryList'; Describe = 'describe-agent-status'; IdParam = '--agent-status-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'user-hierarchy-groups'; List = 'list-user-hierarchy-groups'; Prop = 'UserHierarchyGroupSummaryList'; Describe = 'describe-user-hierarchy-group'; IdParam = '--hierarchy-group-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'task-templates'; List = 'list-task-templates'; Prop = 'TaskTemplates'; Describe = 'get-task-template'; IdParam = '--task-template-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'views'; List = 'list-views'; ListExtra = @('--type', 'CUSTOMER_MANAGED'); Prop = 'ViewsSummaryList'; Describe = 'describe-view'; IdParam = '--view-id'; IdField = 'Id'; NameField = 'Name' },
        @{ Folder = 'rules'; List = 'list-rules'; Prop = 'RuleSummaryList'; Describe = 'describe-rule'; IdParam = '--rule-id'; IdField = 'RuleId'; NameField = 'Name' },
        @{ Folder = 'predefined-attributes'; List = 'list-predefined-attributes'; Prop = 'PredefinedAttributeSummaryList'; Describe = 'describe-predefined-attribute'; IdParam = '--name'; IdField = 'Name'; NameField = 'Name' },
        @{ Folder = 'evaluation-forms'; List = 'list-evaluation-forms'; Prop = 'EvaluationFormSummaryList'; Describe = 'describe-evaluation-form'; IdParam = '--evaluation-form-id'; IdField = 'EvaluationFormId'; NameField = 'Title' }
    )

    foreach ($inst in $instances) {
        $iid = $inst.Id
        $alias = if ($inst.InstanceAlias) { $inst.InstanceAlias } else { $iid }
        Write-Host "Instance $alias ($iid)" -ForegroundColor Yellow
        $cdir = Join-Parts $out 'connect' (Get-SafeName $alias)
        $I = @('--instance-id', $iid)

        $desc = Save-AwsJson (@('connect', 'describe-instance') + $I) (Join-Parts $cdir 'instance.json')
        $instanceArn = if ($desc) { $desc.Instance.Arn } else { $inst.Arn }
        Save-AwsJson (@('connect', 'list-instance-attributes') + $I) (Join-Parts $cdir 'instance-attributes.json') | Out-Null
        foreach ($rt in 'CHAT_TRANSCRIPTS', 'CALL_RECORDINGS', 'SCHEDULED_REPORTS', 'MEDIA_STREAMS', 'CONTACT_TRACE_RECORDS',
            'AGENT_EVENTS', 'REAL_TIME_CONTACT_ANALYSIS_SEGMENTS', 'ATTACHMENTS', 'CONTACT_EVALUATIONS', 'SCREEN_RECORDINGS') {
            Save-AwsJson (@('connect', 'list-instance-storage-configs') + $I + @('--resource-type', $rt)) (Join-Parts $cdir 'storage-configs' "$rt.json") -Quiet | Out-Null
        }

        # Simple lists
        Save-AwsJson (@('connect', 'list-lambda-functions') + $I) (Join-Parts $cdir 'associated-lambdas.json') | Out-Null
        Save-AwsJson (@('connect', 'list-bots', '--lex-version', 'V2') + $I) (Join-Parts $cdir 'associated-lex-bots.json') | Out-Null
        Save-AwsJson (@('connect', 'list-approved-origins') + $I) (Join-Parts $cdir 'approved-origins.json') | Out-Null
        Save-AwsJson (@('connect', 'list-integration-associations') + $I) (Join-Parts $cdir 'integration-associations.json') | Out-Null
        Save-AwsJson (@('connect', 'describe-user-hierarchy-structure') + $I) (Join-Parts $cdir 'user-hierarchy-structure.json') -Quiet | Out-Null
        if ($instanceArn) {
            Save-AwsJson @('connect', 'list-phone-numbers-v2', '--target-arn', $instanceArn) (Join-Parts $cdir 'phone-numbers.json') | Out-Null
        }
        # Users contain names/emails -> local only
        Save-AwsJson (@('connect', 'list-users') + $I) (Join-Parts $localOnly 'connect' (Get-SafeName $alias) 'users.json') | Out-Null

        foreach ($cc in $collections) {
            $dir = Join-Parts $cdir $cc.Folder
            $listArgs = @('connect', $cc.List) + $I
            if ($cc.ListExtra) { $listArgs += $cc.ListExtra }
            $list = Save-AwsJson $listArgs (Join-Parts $dir '_list.json')
            if (-not $list) { continue }
            $items = @($list.($cc.Prop) | Where-Object { $_ })
            Write-Host ("  {0}: {1}" -f $cc.Folder, $items.Count)
            foreach ($item in $items) {
                $id = [string]$item.($cc.IdField)
                $safe = Get-SafeName ([string]$item.($cc.NameField)) $id
                $obj = Save-AwsJson (@('connect', $cc.Describe) + $I + @($cc.IdParam, $id)) (Join-Parts $dir "$safe.json")
                if (-not $obj) { continue }
                Add-Count "Connect $($cc.Folder)"

                if ($cc.Content) {
                    $content = $obj.($cc.Content[0]).($cc.Content[1])
                    # The importable flow JSON (what you paste into "Import flow")
                    if ($content) { Write-TextFile (Join-Parts $dir "$safe.content.json") ([string]$content) }
                }
                switch ($cc.Extra) {
                    'routing-profile-queues' {
                        Save-AwsJson (@('connect', 'list-routing-profile-queues') + $I + @('--routing-profile-id', $id)) (Join-Parts $dir "$safe.queues.json") | Out-Null
                    }
                    'security-profile-permissions' {
                        Save-AwsJson (@('connect', 'list-security-profile-permissions') + $I + @('--security-profile-id', $id)) (Join-Parts $dir "$safe.permissions.json") | Out-Null
                    }
                    'prompt-audio' {
                        $pf = Invoke-AwsJson (@('connect', 'get-prompt-file') + $I + @('--prompt-id', $id))
                        if ($pf -and $pf.PromptPresignedUrl) { Save-Url $pf.PromptPresignedUrl (Join-Parts $dir "$safe.wav") | Out-Null }
                    }
                }
            }
        }
        Add-Count 'Connect instances'
    }

    # Agent workspace third-party apps & app integrations (region level)
    $ai = Join-Parts $out 'connect' '_app-integrations'
    $apps = Save-AwsJson @('appintegrations', 'list-applications') (Join-Parts $ai 'applications.json')
    foreach ($a in @($apps.Applications | Where-Object { $_ })) {
        Save-AwsJson @('appintegrations', 'get-application', '--arn', $a.Arn) (Join-Parts $ai 'applications' "$(Get-SafeName $a.Name).json") | Out-Null
        Add-Count 'Agent workspace apps'
    }
    Save-AwsJson @('appintegrations', 'list-data-integrations') (Join-Parts $ai 'data-integrations.json') | Out-Null
    Save-AwsJson @('appintegrations', 'list-event-integrations') (Join-Parts $ai 'event-integrations.json') | Out-Null
}

# --------------------------------------------------------------------- lex --

if (Test-Section 'Lex') {
    Write-Section 'Lex V2'
    $bots = Invoke-AwsJson @('lexv2-models', 'list-bots')
    foreach ($b in @($bots.botSummaries | Where-Object { $_ })) {
        $bid = $b.botId
        Write-Host "  $($b.botName)"
        $bdir = Join-Parts $out 'lex' (Get-SafeName $b.botName $bid)
        Save-AwsJson @('lexv2-models', 'describe-bot', '--bot-id', $bid) (Join-Parts $bdir 'bot.json') | Out-Null
        $aliases = Save-AwsJson @('lexv2-models', 'list-bot-aliases', '--bot-id', $bid) (Join-Parts $bdir 'aliases.json')
        foreach ($al in @($aliases.botAliasSummaries | Where-Object { $_ })) {
            # Alias settings include which Lambda code hook each locale uses
            Save-AwsJson @('lexv2-models', 'describe-bot-alias', '--bot-id', $bid, '--bot-alias-id', $al.botAliasId) (Join-Parts $bdir 'aliases' "$(Get-SafeName $al.botAliasName).json") | Out-Null
        }
        Save-AwsJson @('lexv2-models', 'list-bot-versions', '--bot-id', $bid) (Join-Parts $bdir 'versions.json') | Out-Null

        # Full bot definition (intents, slots, utterances) of the DRAFT version
        $exp = Invoke-AwsJson @('lexv2-models', 'create-export',
            '--resource-specification', "botExportSpecification={botId=$bid,botVersion=DRAFT}",
            '--file-format', 'LexJson')
        if (-not $exp) { continue }
        $deadline = (Get-Date).AddMinutes(3)
        do {
            Start-Sleep -Seconds 3
            $st = Invoke-AwsJson @('lexv2-models', 'describe-export', '--export-id', $exp.exportId)
        } while ($st -and $st.exportStatus -eq 'InProgress' -and (Get-Date) -lt $deadline)
        if ($st -and $st.exportStatus -eq 'Completed') {
            $zip = Join-Parts $bdir 'bot-export.zip'
            if (Save-Url $st.downloadUrl $zip) { Expand-Zip $zip (Join-Parts $bdir 'definition') }  # zip kept: it is directly re-importable
            Add-Count 'Lex bots'
        } else {
            Add-Warning "Lex export for $($b.botName) did not complete (status: $($st.exportStatus))."
        }
    }
}

# ---------------------------------------------------------------- dynamodb --

if (Test-Section 'DynamoDB') {
    Write-Section 'DynamoDB'
    $tables = Invoke-AwsJson @('dynamodb', 'list-tables')
    foreach ($t in @($tables.TableNames | Where-Object { $_ })) {
        Write-Host "  $t"
        $tdir = Join-Parts $out 'dynamodb' $t
        Save-AwsJson @('dynamodb', 'describe-table', '--table-name', $t) (Join-Parts $tdir 'table.json') | Out-Null
        Save-AwsJson @('dynamodb', 'describe-time-to-live', '--table-name', $t) (Join-Parts $tdir 'ttl.json') -Quiet | Out-Null
        if ($IncludeDynamoData) {
            # Data may contain customer info -> local only. CLI auto-paginates the scan.
            Save-AwsJson @('dynamodb', 'scan', '--table-name', $t) (Join-Parts $localOnly 'dynamodb' "$t.items.json") | Out-Null
        }
        Add-Count 'DynamoDB tables'
    }
}

# ---------------------------------------------------------- cloudformation --

if (Test-Section 'CloudFormation') {
    Write-Section 'CloudFormation / CDK'
    $stacks = Invoke-AwsJson @('cloudformation', 'list-stacks', '--stack-status-filter',
        'CREATE_COMPLETE', 'UPDATE_COMPLETE', 'UPDATE_ROLLBACK_COMPLETE', 'ROLLBACK_COMPLETE', 'IMPORT_COMPLETE', 'UPDATE_ROLLBACK_FAILED')
    foreach ($s in @($stacks.StackSummaries | Where-Object { $_ })) {
        Write-Host "  $($s.StackName)"
        $sdir = Join-Parts $out 'cloudformation' (Get-SafeName $s.StackName)
        Save-AwsJson @('cloudformation', 'describe-stacks', '--stack-name', $s.StackName) (Join-Parts $sdir 'stack.json') | Out-Null
        $tpl = Invoke-AwsJson @('cloudformation', 'get-template', '--stack-name', $s.StackName, '--template-stage', 'Original')
        if ($tpl -and $tpl.TemplateBody) {
            if ($tpl.TemplateBody -is [string]) {
                $ext = if ($tpl.TemplateBody.TrimStart().StartsWith('{')) { 'json' } else { 'yaml' }
                Write-TextFile (Join-Parts $sdir "template.$ext") $tpl.TemplateBody
            } else {
                Write-TextFile (Join-Parts $sdir 'template.json') ($tpl.TemplateBody | ConvertTo-Json -Depth 100)
            }
        }
        Add-Count 'CloudFormation stacks'
    }
}

# ------------------------------------------------------------- api gateway --

if (Test-Section 'ApiGateway') {
    Write-Section 'API Gateway'
    $gdir = Join-Parts $out 'apigateway'
    $rest = Save-AwsJson @('apigateway', 'get-rest-apis') (Join-Parts $gdir 'rest-apis.json')
    foreach ($api in @($rest.items | Where-Object { $_ })) {
        $adir = Join-Parts $gdir 'rest' (Get-SafeName "$($api.name)_$($api.id)")
        $stages = Save-AwsJson @('apigateway', 'get-stages', '--rest-api-id', $api.id) (Join-Parts $adir 'stages.json')
        Save-AwsJson @('apigateway', 'get-resources', '--rest-api-id', $api.id, '--embed', 'methods') (Join-Parts $adir 'resources.json') | Out-Null
        foreach ($stg in @($stages.item | Where-Object { $_ })) {
            $file = Join-Parts $adir "openapi-$($stg.stageName).json"
            New-Item -ItemType Directory -Force -Path $adir | Out-Null
            Invoke-Aws @('apigateway', 'get-export', '--rest-api-id', $api.id, '--stage-name', $stg.stageName,
                '--export-type', 'oas30', '--parameters', 'extensions=apigateway', $file) | Out-Null
        }
        Add-Count 'REST APIs'
    }
    $v2 = Save-AwsJson @('apigatewayv2', 'get-apis') (Join-Parts $gdir 'http-websocket-apis.json')
    foreach ($api in @($v2.Items | Where-Object { $_ })) {
        $adir = Join-Parts $gdir 'v2' (Get-SafeName "$($api.Name)_$($api.ApiId)")
        Save-AwsJson @('apigatewayv2', 'get-routes', '--api-id', $api.ApiId) (Join-Parts $adir 'routes.json') | Out-Null
        Save-AwsJson @('apigatewayv2', 'get-integrations', '--api-id', $api.ApiId) (Join-Parts $adir 'integrations.json') | Out-Null
        Save-AwsJson @('apigatewayv2', 'get-stages', '--api-id', $api.ApiId) (Join-Parts $adir 'stages.json') | Out-Null
        if ($api.ProtocolType -eq 'HTTP') {
            New-Item -ItemType Directory -Force -Path $adir | Out-Null
            Invoke-Aws @('apigatewayv2', 'export-api', '--api-id', $api.ApiId, '--output-type', 'JSON',
                '--specification', 'OAS30', (Join-Parts $adir 'openapi.json')) | Out-Null
        }
        Add-Count 'HTTP/WebSocket APIs'
    }
}

# ---------------------------------------------------------- step functions --

if (Test-Section 'StepFunctions') {
    Write-Section 'Step Functions'
    $sms = Invoke-AwsJson @('stepfunctions', 'list-state-machines')
    foreach ($sm in @($sms.stateMachines | Where-Object { $_ })) {
        $sdir = Join-Parts $out 'stepfunctions' (Get-SafeName $sm.name)
        $d = Save-AwsJson @('stepfunctions', 'describe-state-machine', '--state-machine-arn', $sm.stateMachineArn) (Join-Parts $sdir 'state-machine.json')
        if ($d) {
            Write-TextFile (Join-Parts $sdir 'definition.asl.json') $d.definition
            if ($d.roleArn) { $roleArns[$d.roleArn] = $true }
            Add-Count 'State machines'
        }
    }
}

# ------------------------------------------------------------- eventbridge --

if (Test-Section 'EventBridge') {
    Write-Section 'EventBridge'
    $edir = Join-Parts $out 'eventbridge'
    $buses = Save-AwsJson @('events', 'list-event-buses') (Join-Parts $edir 'event-buses.json')
    foreach ($bus in @($buses.EventBuses | Where-Object { $_ })) {
        $rules = Save-AwsJson @('events', 'list-rules', '--event-bus-name', $bus.Name) (Join-Parts $edir (Get-SafeName $bus.Name) '_rules.json')
        foreach ($r in @($rules.Rules | Where-Object { $_ })) {
            Save-AwsJson @('events', 'list-targets-by-rule', '--rule', $r.Name, '--event-bus-name', $bus.Name) (Join-Parts $edir (Get-SafeName $bus.Name) "$(Get-SafeName $r.Name).targets.json") | Out-Null
            Add-Count 'EventBridge rules'
        }
    }
    $sched = Invoke-AwsJson @('scheduler', 'list-schedules') -Quiet
    foreach ($s in @($sched.Schedules | Where-Object { $_ })) {
        Save-AwsJson @('scheduler', 'get-schedule', '--name', $s.Name, '--group-name', $s.GroupName) (Join-Parts $edir 'schedules' "$(Get-SafeName $s.GroupName)_$(Get-SafeName $s.Name).json") | Out-Null
        Add-Count 'EventBridge schedules'
    }
}

# ---------------------------------------------------------------------- s3 --

if (Test-Section 'S3') {
    Write-Section 'S3'
    if (-not $S3Bucket) {
        Write-Host '  No -S3Bucket given; bucket names are in inventory\s3-buckets.json. Re-run with -Sections S3 -S3Bucket <names> for chat-client/site buckets.'
    }
    foreach ($b in @($S3Bucket)) {
        if (-not $b) { continue }
        Write-Host "  syncing s3://$b"
        $bdir = Join-Parts $out 's3' $b
        Save-AwsJson @('s3api', 'get-bucket-policy', '--bucket', $b) (Join-Parts $bdir '_bucket-config' 'policy.json') -Quiet | Out-Null
        Save-AwsJson @('s3api', 'get-bucket-website', '--bucket', $b) (Join-Parts $bdir '_bucket-config' 'website.json') -Quiet | Out-Null
        Save-AwsJson @('s3api', 'get-bucket-cors', '--bucket', $b) (Join-Parts $bdir '_bucket-config' 'cors.json') -Quiet | Out-Null
        $syncArgs = @('s3', 'sync', "s3://$b", (Join-Parts $bdir 'files'), '--only-show-errors', '--region', $Region)
        if ($AwsProfile) { $syncArgs += @('--profile', $AwsProfile) }
        & aws @syncArgs
        if ($LASTEXITCODE -ne 0) { Add-Warning "s3 sync failed for $b" } else { Add-Count 'S3 buckets synced' }
    }
}

# -------------------------------------------------------------- cloudfront --

if (Test-Section 'CloudFront') {
    Write-Section 'CloudFront'
    $cdir = Join-Parts $out 'cloudfront'
    $dists = Save-AwsJson @('cloudfront', 'list-distributions') (Join-Parts $cdir 'distributions.json')
    foreach ($d in @($dists.DistributionList.Items | Where-Object { $_ })) {
        Save-AwsJson @('cloudfront', 'get-distribution-config', '--id', $d.Id) (Join-Parts $cdir "$($d.Id).config.json") | Out-Null
        Add-Count 'CloudFront distributions'
    }
    $cff = Save-AwsJson @('cloudfront', 'list-functions') (Join-Parts $cdir 'functions.json')
    foreach ($f in @($cff.FunctionList.Items | Where-Object { $_ })) {
        $fdir = Join-Parts $cdir 'functions'
        New-Item -ItemType Directory -Force -Path $fdir | Out-Null
        Invoke-Aws @('cloudfront', 'get-function', '--name', $f.Name, '--stage', 'LIVE', (Join-Parts $fdir "$(Get-SafeName $f.Name).js")) -Quiet | Out-Null
    }
}

# ----------------------------------------------------------------- amplify --

if (Test-Section 'Amplify') {
    Write-Section 'Amplify'
    $apps = Invoke-AwsJson @('amplify', 'list-apps')
    foreach ($a in @($apps.apps | Where-Object { $_ })) {
        $adir = Join-Parts $out 'amplify' (Get-SafeName $a.name)
        Write-TextFile (Join-Parts $adir 'app.json') ($a | ConvertTo-Json -Depth 20)
        Save-AwsJson @('amplify', 'list-branches', '--app-id', $a.appId) (Join-Parts $adir 'branches.json') | Out-Null
        Add-Count 'Amplify apps'
    }
}

# ------------------------------------------------------ amazon q in connect --

if (Test-Section 'QConnect') {
    Write-Section 'Amazon Q in Connect'
    $qdir = Join-Parts $out 'qconnect'
    $assistants = Save-AwsJson @('qconnect', 'list-assistants') (Join-Parts $qdir 'assistants.json')
    foreach ($as in @($assistants.assistantSummaries | Where-Object { $_ })) {
        $adir = Join-Parts $qdir 'assistants' (Get-SafeName $as.name $as.assistantId)
        Save-AwsJson @('qconnect', 'get-assistant', '--assistant-id', $as.assistantId) (Join-Parts $adir 'assistant.json') | Out-Null
        $prompts = Save-AwsJson @('qconnect', 'list-ai-prompts', '--assistant-id', $as.assistantId) (Join-Parts $adir 'ai-prompts.json') -Quiet
        foreach ($p in @($prompts.aiPromptSummaries | Where-Object { $_ })) {
            Save-AwsJson @('qconnect', 'get-ai-prompt', '--assistant-id', $as.assistantId, '--ai-prompt-id', $p.aiPromptId) (Join-Parts $adir 'ai-prompts' "$(Get-SafeName $p.name).json") | Out-Null
        }
        $agents = Save-AwsJson @('qconnect', 'list-ai-agents', '--assistant-id', $as.assistantId) (Join-Parts $adir 'ai-agents.json') -Quiet
        foreach ($g in @($agents.aiAgentSummaries | Where-Object { $_ })) {
            Save-AwsJson @('qconnect', 'get-ai-agent', '--assistant-id', $as.assistantId, '--ai-agent-id', $g.aiAgentId) (Join-Parts $adir 'ai-agents' "$(Get-SafeName $g.name).json") | Out-Null
        }
        Add-Count 'Q in Connect assistants'
    }
    $kbs = Save-AwsJson @('qconnect', 'list-knowledge-bases') (Join-Parts $qdir 'knowledge-bases.json')
    foreach ($kb in @($kbs.knowledgeBaseSummaries | Where-Object { $_ })) {
        $kdir = Join-Parts $qdir 'knowledge-bases' (Get-SafeName $kb.name $kb.knowledgeBaseId)
        Save-AwsJson @('qconnect', 'get-knowledge-base', '--knowledge-base-id', $kb.knowledgeBaseId) (Join-Parts $kdir 'knowledge-base.json') | Out-Null
        Save-AwsJson @('qconnect', 'list-contents', '--knowledge-base-id', $kb.knowledgeBaseId) (Join-Parts $kdir 'contents.json') -Quiet | Out-Null
    }
}

# ----------------------------------------------------------------- bedrock --

if (Test-Section 'Bedrock') {
    Write-Section 'Bedrock agents / knowledge bases / prompts'
    $bdir = Join-Parts $out 'bedrock'
    $agents = Save-AwsJson @('bedrock-agent', 'list-agents') (Join-Parts $bdir 'agents.json')
    foreach ($ag in @($agents.agentSummaries | Where-Object { $_ })) {
        $adir = Join-Parts $bdir 'agents' (Get-SafeName $ag.agentName $ag.agentId)
        $a = Save-AwsJson @('bedrock-agent', 'get-agent', '--agent-id', $ag.agentId) (Join-Parts $adir 'agent.json')
        if ($a -and $a.agent.agentResourceRoleArn) { $roleArns[$a.agent.agentResourceRoleArn] = $true }
        $groups = Save-AwsJson @('bedrock-agent', 'list-agent-action-groups', '--agent-id', $ag.agentId, '--agent-version', 'DRAFT') (Join-Parts $adir 'action-groups.json') -Quiet
        foreach ($g in @($groups.actionGroupSummaries | Where-Object { $_ })) {
            Save-AwsJson @('bedrock-agent', 'get-agent-action-group', '--agent-id', $ag.agentId, '--agent-version', 'DRAFT', '--action-group-id', $g.actionGroupId) (Join-Parts $adir 'action-groups' "$(Get-SafeName $g.actionGroupName).json") | Out-Null
        }
        Save-AwsJson @('bedrock-agent', 'list-agent-knowledge-bases', '--agent-id', $ag.agentId, '--agent-version', 'DRAFT') (Join-Parts $adir 'knowledge-bases.json') -Quiet | Out-Null
        Add-Count 'Bedrock agents'
    }
    $kbs = Save-AwsJson @('bedrock-agent', 'list-knowledge-bases') (Join-Parts $bdir 'knowledge-bases.json')
    foreach ($kb in @($kbs.knowledgeBaseSummaries | Where-Object { $_ })) {
        $kdir = Join-Parts $bdir 'knowledge-bases' (Get-SafeName $kb.name $kb.knowledgeBaseId)
        Save-AwsJson @('bedrock-agent', 'get-knowledge-base', '--knowledge-base-id', $kb.knowledgeBaseId) (Join-Parts $kdir 'knowledge-base.json') | Out-Null
        Save-AwsJson @('bedrock-agent', 'list-data-sources', '--knowledge-base-id', $kb.knowledgeBaseId) (Join-Parts $kdir 'data-sources.json') | Out-Null
    }
    $prompts = Save-AwsJson @('bedrock-agent', 'list-prompts') (Join-Parts $bdir 'prompts.json') -Quiet
    foreach ($p in @($prompts.promptSummaries | Where-Object { $_ })) {
        Save-AwsJson @('bedrock-agent', 'get-prompt', '--prompt-identifier', $p.id) (Join-Parts $bdir 'prompts' "$(Get-SafeName $p.name).json") | Out-Null
    }
}

# ------------------------------------------------------- customer profiles --

if (Test-Section 'CustomerProfiles') {
    Write-Section 'Customer Profiles'
    $pdir = Join-Parts $out 'customer-profiles'
    $domains = Save-AwsJson @('customer-profiles', 'list-domains') (Join-Parts $pdir 'domains.json')
    foreach ($dm in @($domains.Items | Where-Object { $_ })) {
        $ddir = Join-Parts $pdir (Get-SafeName $dm.DomainName)
        Save-AwsJson @('customer-profiles', 'get-domain', '--domain-name', $dm.DomainName) (Join-Parts $ddir 'domain.json') | Out-Null
        Save-AwsJson @('customer-profiles', 'list-integrations', '--domain-name', $dm.DomainName) (Join-Parts $ddir 'integrations.json') | Out-Null
        $types = Save-AwsJson @('customer-profiles', 'list-profile-object-types', '--domain-name', $dm.DomainName) (Join-Parts $ddir 'object-types.json')
        foreach ($t in @($types.Items | Where-Object { $_ })) {
            Save-AwsJson @('customer-profiles', 'get-profile-object-type', '--domain-name', $dm.DomainName, '--object-type-name', $t.ObjectTypeName) (Join-Parts $ddir 'object-types' "$(Get-SafeName $t.ObjectTypeName).json") | Out-Null
        }
        Add-Count 'Customer Profiles domains'
    }
}

# --------------------------------------------------------------- iam roles --

if ($roleArns.Count -gt 0) {
    Write-Section 'IAM roles used by exported resources'
    foreach ($arn in @($roleArns.Keys)) {
        $roleName = ($arn -split '/')[-1]
        $rdir = Join-Parts $out 'iam' 'roles' $roleName
        $role = Save-AwsJson @('iam', 'get-role', '--role-name', $roleName) (Join-Parts $rdir 'role.json')
        if (-not $role) { continue }
        $inline = Invoke-AwsJson @('iam', 'list-role-policies', '--role-name', $roleName)
        foreach ($pn in @($inline.PolicyNames | Where-Object { $_ })) {
            Save-AwsJson @('iam', 'get-role-policy', '--role-name', $roleName, '--policy-name', $pn) (Join-Parts $rdir "inline-$(Get-SafeName $pn).json") | Out-Null
        }
        $att = Save-AwsJson @('iam', 'list-attached-role-policies', '--role-name', $roleName) (Join-Parts $rdir 'attached-policies.json')
        foreach ($ap in @($att.AttachedPolicies | Where-Object { $_ })) {
            if ($ap.PolicyArn -like 'arn:aws:iam::aws:*') { continue }  # AWS-managed, no need to copy
            $pol = Invoke-AwsJson @('iam', 'get-policy', '--policy-arn', $ap.PolicyArn)
            if ($pol) {
                Save-AwsJson @('iam', 'get-policy-version', '--policy-arn', $ap.PolicyArn, '--version-id', $pol.Policy.DefaultVersionId) (Join-Parts $rdir "managed-$(Get-SafeName $ap.PolicyName).json") | Out-Null
            }
        }
        Add-Count 'IAM roles'
    }
}

# ---------------------------------------------------------------- wrap up --

$gitignore = Join-Parts $out '.gitignore'
if (-not (Test-Path $gitignore)) {
    Write-TextFile $gitignore "# Secrets, customer data and PII from the export - keep these off GitHub`n_local-only/`n*.zip`n"
}

$lines = @(
    "# AWS export - account $accountId, $Region",
    '',
    "Exported $(Get-Date -Format 'yyyy-MM-dd HH:mm zzz') by $($identity.Arn) using Export-AwsForDecommission.ps1.",
    '',
    '| Item | Count |',
    '|---|---|'
)
foreach ($k in $script:Summary.Keys) { $lines += "| $k | $($script:Summary[$k]) |" }
$lines += @('', 'Notes:',
    '- `connect/<instance>/contact-flows/*.content.json` is the flow JSON you can import into a new instance.',
    '- `lex/<bot>/bot-export.zip` (ignored by Git; the unzipped `definition/` is committed) can be imported into Lex V2.',
    '- Lambda environment variables, DynamoDB items, Connect users and secret names are only in `_local-only/` (not committed).',
    "- $($script:Warnings.Count) warning(s); see _export-warnings.log.")
Write-TextFile (Join-Parts $out 'README.md') ($lines -join "`n")
Write-TextFile (Join-Parts $out '_export-warnings.log') (($script:Warnings | ForEach-Object { $_ }) -join "`n")

Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
$script:Summary.GetEnumerator() | ForEach-Object { Write-Host ("  {0,-28} {1}" -f $_.Key, $_.Value) }
Write-Host "  Warnings: $($script:Warnings.Count) (see _export-warnings.log)"
Write-Host "Output: $out"

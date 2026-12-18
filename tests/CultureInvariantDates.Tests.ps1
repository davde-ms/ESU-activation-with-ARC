$scriptsRoot = Join-Path $PSScriptRoot '..\Scripts'

function Test-StringExpression {
    param([object]$Ast)

    return $Ast -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $Ast -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
}

function Get-CultureSensitiveDateFormatting {
    param([string]$Path)

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Unable to parse '$Path': $($parseErrors.Message -join '; ')" }

    $name = Split-Path -Path $Path -Leaf
    $findings = [System.Collections.Generic.List[string]]::new()
    # Get-Date -Format and -UFormat always use the caller's culture, including its calendar and separators.
    foreach ($command in $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-Date'
    }, $true)) {
        $formatParameters = @($command.CommandElements | Where-Object {
            $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -in @('Format', 'UFormat')
        })
        if ($formatParameters.Count -gt 0) { $findings.Add("${name}:$($command.Extent.StartLineNumber): $($command.Extent.Text)") }
    }
    # A custom date pattern passed to ToString without a format provider uses the caller's culture.
    foreach ($call in $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
            $node.Member.Value -eq 'ToString'
    }, $true)) {
        $arguments = @($call.Arguments)
        if ($arguments.Count -eq 1 -and (Test-StringExpression $arguments[0]) -and $arguments[0].Value -cmatch 'yy|HH') {
            $findings.Add("${name}:$($call.Extent.StartLineNumber): $($call.Extent.Text)")
        }
    }
    # The -f operator also formats dates with the caller's culture.
    foreach ($expression in $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.BinaryExpressionAst] -and
            $node.Operator -eq [System.Management.Automation.Language.TokenKind]::Format
    }, $true)) {
        if ((Test-StringExpression $expression.Left) -and $expression.Left.Value -cmatch '\{\d+(,[^}:]*)?:[^}]*(yy|HH)') {
            $findings.Add("${name}:$($expression.Extent.StartLineNumber): $($expression.Extent.Text)")
        }
    }
    return $findings.ToArray()
}

Describe 'Culture-invariant date formatting' {
    It 'formats every custom date and time pattern with the invariant culture' {
        $findings = @(Get-ChildItem -LiteralPath $scriptsRoot -Filter '*.ps1' -Recurse |
            ForEach-Object { Get-CultureSensitiveDateFormatting -Path $_.FullName })

        ($findings -join [Environment]::NewLine) | Should Be ''
    }
}

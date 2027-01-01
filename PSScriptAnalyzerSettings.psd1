@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # The tool prints a human-readable report to the console on purpose.
        'PSAvoidUsingWriteHost'
    )
}

@{
    # Every rule runs. The four excluded rules state local naming conventions on
    # helper functions: approved verbs, singular nouns, ShouldProcess on a
    # mission-scoped writer, and Write-Host in the progress helper. None of them
    # is a correctness or a security rule, and each one names a deliberate
    # choice, so excluding them keeps the gate on findings that matter.
    ExcludeRules = @(
        'PSUseApprovedVerbs'
        'PSUseSingularNouns'
        'PSUseShouldProcessForStateChangingFunctions'
        'PSAvoidUsingWriteHost'
    )
}

# Target is determined from $script:Params["AppRemovalTarget"] or defaults to "AllUsers"
# Target values: "AllUsers" (removes for all users + from image), "CurrentUser", or the full name of a specific user
function Get-TargetUserForAppRemoval {
    if ($script:Params.ContainsKey("AppRemovalTarget")) {
        $target = $script:Params["AppRemovalTarget"]
        if ($target -in 'AllUsers', 'CurrentUser') { return $target }
        return (Get-QualifiedUserName -UserName $target)
    }
    
    return "AllUsers"
}

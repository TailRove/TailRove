# Shared by the two release stages. Keep separate receipts and bind retries
# to the exact bytes Apple received. Call with errexit and pipefail enabled.
notarize_payload() (
    local payload=$1 out=$2 work=$3 receipt digest id status
    local profile=${TAILROVE_NOTARY_PROFILE:-TailRove-Notary}
    receipt="$out/notary-submission.json"
    digest=$(shasum -a 256 "$payload" | cut -d' ' -f1)
    if [[ ! -e "$receipt" ]]; then
        [[ ! -e "$out/submitted.sha256" ]] || {
            echo "Submission interrupted. Check notarytool history before retrying." >&2; exit 1;
        }
        xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null
        printf '%s\n' "$digest" > "$out/submitted.sha256"
        xcrun notarytool submit "$payload" --keychain-profile "$profile" --no-wait --output-format json > "$receipt"
    fi
    [[ "$digest" == "$(cat "$out/submitted.sha256")" ]] || { echo "Submitted file changed." >&2; exit 1; }
    id=$(plutil -extract id raw "$receipt")
    [[ "$id" =~ ^[a-fA-F0-9-]{36}$ ]] || exit 1
    echo "Waiting for Apple. Run this command again to resume after a timeout."
    if ! xcrun notarytool wait "$id" --keychain-profile "$profile" --timeout 15m --output-format json > "$work/result.json"; then
        xcrun notarytool info "$id" --keychain-profile "$profile" --output-format json > "$work/result.json"
    fi
    mv "$work/result.json" "$out/notary-result.json"
    [[ "$(plutil -extract id raw "$out/notary-result.json")" == "$id" ]]
    status=$(plutil -extract status raw "$out/notary-result.json")
    if [[ "$status" == "In Progress" ]]; then
        echo "Apple is still processing the submission. Rerun to resume." >&2
        exit 1
    elif [[ "$status" != Accepted ]]; then
        xcrun notarytool log "$id" --keychain-profile "$profile" > "$out/notary-log.json"
        echo "Apple did not accept the file. Review the private notary log." >&2
        exit 1
    fi
    xcrun notarytool log "$id" --keychain-profile "$profile" > "$work/log.json"
    [[ "$(plutil -extract sha256 raw "$work/log.json")" == "$digest" ]]
    mv "$work/log.json" "$out/notary-log.json"
)

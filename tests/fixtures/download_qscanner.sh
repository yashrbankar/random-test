# Excerpt of Qualys' download_qscanner.sh (v5.2.0) used to test URL parsing. Not executed.
get_artifact_value() {
    case "$1" in
        linux-amd64) echo https://cask.example.com/cs/p/abc/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.linux-amd64.tar.gz;;
        linux-arm64) echo https://cask.example.com/cs/p/def/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.linux-arm64.tar.gz;;
        darwin-amd64) echo https://cask.example.com/cs/p/ghi/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.darwin-amd64.tar.gz;;
        darwin-arm64) echo https://cask.example.com/cs/p/jkl/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.darwin-arm64.tar.gz;;
        windows-amd64) echo https://cask.example.com/cs/p/mno/o/cs/qscanner/5.2.0-3/qscanner-5.2.0-3.windows-amd64.zip;;
        windows-arm64) echo  ;;
        *) echo "" ;;
    esac
}

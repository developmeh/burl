# idle-spec.sh runs `bash -e <this>` where it runs idle.sh: this hands the
# run to burl-boxd ($BURL_BOXD), under the same inputs (plan 1352, S3).
exec "$BURL_BOXD" idle-poweroff

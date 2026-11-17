# deskbox-spec.sh runs `bash <this> <mode>` where it runs deskbox.sh: this
# hands the run to burl-boxd ($BURL_BOXD), so the same spec, with the
# same stubs, drives both (plan 1352, slice S2). deskbox.sh's stat mode
# is `stat --login` here, with its STAT_SH as STAT_CMD.
if [ "$1" = stat ]; then
  [ -z "$STAT_SH" ] || STAT_CMD="$BASH $STAT_SH" exec "$BURL_BOXD" stat --login
  exec "$BURL_BOXD" stat --login
fi
exec "$BURL_BOXD" "$@"

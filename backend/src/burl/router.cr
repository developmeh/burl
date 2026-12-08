# The router (plan 1629): one machine serving several notebooks on one
# port. Required by `cli.cr`, which is where a router is started
# (ADR-0034 §6, amended 2026-11-21). `router/settings.cr`,
# `router/socket_path.cr` and `router/control.cr` hold no listening socket
# of their own and are what a program that only talks to the service
# requires.
require "./router/settings"
require "./router/socket_path"
require "./router/control"
require "./router/service"
require "./router/cli"
require "./router/upgrade_cli"
require "./router/hosts"
require "./router/run"

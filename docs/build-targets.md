# Build targets

Generated from the project's `flow.yaml` files by
[sphinx-dv-flow](https://github.com/dv-flow/sphinx-dv-flow): every task the
`fw.proto.chi` package publishes, with what it consumes and produces.

The `root` tasks are the command-line targets (`dfm run <name>`). The
`export` tasks are the file sets another project imports to use the kit (see
{doc}`getting-started`).

```{eval-rst}
.. dvf:autopackage:: fw.proto.chi
```

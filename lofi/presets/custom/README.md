# Custom lofi presets

Put your own preset JSON files here (one preset per `*.json` file). The
generator appends them after the built-in presets of the same engine:

```sh
blood run lofi_render.preset -- new "MY PAD" --engine pad --variant 0 \
    --macro tone=0.7,movement=0.8,attack=0.4,release=0.7,tape=0.5,space=0.6,bed=0.1 \
    --out lofi/presets/custom/my_pad.json
python3 tools/gen_lofi_presets.py --write
python3 tools/gen_lofi_presets.py --check
```

Custom presets are baked into the firmware as extra built-ins (they shift user
slot indices by the largest per-engine built-in count; the default 24
presets keep indices 0..23 when this directory has no `*.json` files). See
`docs/firmware/presets.md` for the schema, host tool and live SysEx loading.

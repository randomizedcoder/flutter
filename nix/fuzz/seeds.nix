# Seed corpora as printf(1) format strings (\xNN escapes; no % signs).
# Byte 0 of every seed is the harness's mode selector.
{ lib }:

{
  standard_codec = [
    "\\x00\\x00" # null
    "\\x00\\x07\\x05hello" # string
    "\\x00\\x03\\x2a\\x00\\x00\\x00" # int32
    "\\x00\\x0c\\x02\\x07\\x01a\\x01" # list [ "a", true ]
    "\\x00\\x0d\\x01\\x07\\x01k\\x03\\x01\\x00\\x00\\x00" # map { k: 1 }
    "\\x00\\x08\\x03abc" # uint8 list
    "\\x00\\x0a\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00" # int64 list
    "\\x01\\x07\\x03foo\\x00" # method call foo(null)
    "\\x02\\x00\\x07\\x02ok" # success envelope
    "\\x02\\x01\\x07\\x01e\\x07\\x01m\\x00" # error envelope
  ];

  fl_standard_codec = [
    "\\x00\\x00"
    "\\x00\\x07\\x05hello"
    "\\x00\\x03\\x2a\\x00\\x00\\x00"
    "\\x00\\x0c\\x02\\x07\\x01a\\x01"
    "\\x00\\x0d\\x01\\x07\\x01k\\x03\\x01\\x00\\x00\\x00"
    "\\x00\\x0e\\x01\\x00\\x00\\x00\\x00\\x00\\x80\\x3f" # float32 list
    "\\x01\\x07\\x03foo\\x00"
    "\\x02\\x00\\x07\\x02ok"
    "\\x02\\x01\\x07\\x01e\\x07\\x01m\\x00"
  ];

  json_codec = [
    "\\x00{\"a\":[1,2.5,\"x\",null,true,false]}"
    "\\x01{\"method\":\"m\",\"args\":{\"x\":1}}"
    "\\x04[\"ok\"]"
    "\\x04[\"code\",\"message\",{\"d\":1}]"
    "\\x02[1,{\"k\":\"v\"},-3.5e10,\"\\\\u00e9\"]"
    "\\x03{\"method\":\"TextInput.setEditingState\",\"args\":{\"text\":\"hi\",\"selectionBase\":0,\"selectionExtent\":2}}"
    "\\x03[\"error\",\"msg\",null]"
  ];

  text_input_model = [
    "\\x00\\x00\\x05abcde\\x01\\x02\\x01\\x01\\x08\\x03\\x02a\\x02b\\x00x\\x0b"
    "\\x00\\x03\\x04\\x02\\x00\\x00\\x00\\x00\\x13\\x01\\x00\\x00\\x09\\x0b\\x0a\\xff\\x03"
    "\\x01\\x08\\x04\\x00\\x01\\x01\\x00\\x0d\\x0d\\x0b\\x09"
    "\\x01\\x03\\x04\\x02\\x00\\x01\\x01\\x00\\x00\\x00\\x0a\\x02\\x04\\x09"
  ];

  fml_codecs = [
    "\\x00hello world"
    "\\x00\\x00\\xff\\x10"
    "\\x01\\x00\\x01\\x02\\xfe"
    "\\x02h\\xc3\\xa9llo \\xe2\\x82\\xac \\xf0\\x9f\\x98\\x80"
    "\\x03flutter\\x00--foo=bar\\x00--\\x00positional"
  ];
}

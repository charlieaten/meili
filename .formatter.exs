dsl = [
  field: 2,
  field: 3,
  source: 1,
  uid: 1,
  primary_key: 1,
  searchable_attributes: 1,
  filterable_attributes: 1,
  sortable_attributes: 1
]

[
  inputs: ["{mix,.formatter}.exs", "{lib,test}/**/*.{ex,exs}"],
  locals_without_parens: dsl,
  export: [locals_without_parens: dsl]
]

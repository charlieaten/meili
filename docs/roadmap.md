# Atomic index rebuilds in Meili

**Design note.** The rebuild, swap and lifecycle APIs below are proposed.
The existing `Meili.index_all/3` replaces supplied documents and leaves
absent IDs in the index.

## When to rebuild

Use `index_all` for incremental changes. Use `rebuild` when the input is the
complete desired dataset, especially after deletions or changes to normalization,
field mappings or settings. Readers keep using the same live UID throughout.
A successful swap makes the entire new dataset visible at once.

## Proposed API

A staging index is an ordinary `Meili.Index`. An explicit physical UID takes
precedence over deployment overrides. Keep the schema for serialization, query
validation, settings and hit decoding. Resolve the live UID from configuration
once per rebuild and derive a unique staging UID from it.

```elixir
staging = Meili.Index.new(VenueIndex, uid: "venues_build_123")

Meili.create_index!(staging) |> Meili.await!()
Meili.ensure_index!(staging)
Meili.index_all!(staging, documents)
Meili.search!(staging, "김밥천국")

Meili.swap_indexes!(VenueIndex, staging) |> Meili.await!()
# Staging now holds the previous live data. Delete only after verifying publication.
Meili.delete_index!(staging) |> Meili.await!()
```

Accept UID strings, schema modules and physical index structs. A list of pairs
should submit a single atomic request for related indexes.

```elixir
Meili.swap_indexes!([{"venues", "venues_next"}, {"locations", "locations_next"}])
|> Meili.await!()
```

The high-level operation waits for completion like `index_all`. Offer a streaming
shortcut and a callback for multiple sources or pre-publication checks.

```elixir
documents = Stream.map(records, &VenueIndex.from_venue/1)

Meili.rebuild!(VenueIndex, documents, batch_size: 500, keep_previous?: true)
```

```elixir
Meili.rebuild!(VenueIndex, fn staging ->
  Meili.index_all!(staging, local_venues())
  Meili.index_all!(staging, imported_venues())

  case Meili.search!(staging, "김밥천국").hits do
    [] -> {:error, :missing_expected_venue}
    _ -> :ok
  end
end)
```

## Publication and recovery

1. Check permissions and capacity for two indexes. Create a fresh staging index
   with the declared primary key. Never reuse an existing staging UID.
2. Apply settings to staging only. Restore omitted managed attributes to the
   Meilisearch defaults. Decide how to preserve unmanaged settings such as
   synonyms, typo tolerance and ranking rules before adopting this in production.
3. Await every settings and document task. Reject an empty build unless
   `allow_empty?: true`. Validate callback success and require all its writes to
   finish before publishing. External callback side effects cannot be rolled back.
4. On a build error or exception, leave live untouched and attempt to remove
   only the staging index owned by this build. Define a first-deployment path
   for a missing live index before relying on a two-index swap.
5. Submit the swap once and await its task. Persist both physical UIDs and
   the task UID when available. If submission or polling times out, retain
   both indexes and reconcile the outcome before retrying or deleting anything.
   A second successful swap would reverse the first.
6. After confirmed publication, retain the old index when requested or clean
   it up. Report cleanup failures separately from publication failures.
   Return a proposed `Meili.RebuildResult` with live and retained previous UIDs,
   document and batch counts, duration and swap task UID. Rollback is another
   swap and requires accounting for writes since publication.

## Coordinating concurrent writes

Atomic publication does not guarantee fresh data. If a venue changes after
it was streamed, an incremental update to live can disappear at cutover.
Meilisearch swaps documents, settings and task history, while enqueued tasks
stay associated with their original UIDs.

Before switching scheduled full reindexes to `rebuild`, serialize builds per
live UID and decide how to coordinate incremental writes and deletions.
Options include pausing and durably queuing writes, ordered dual writes, or
replaying a durable change log with a worker and a coordinated final
cutover. Keep this source-specific coordination in the application. Test a concurrent
edit, deletion, failed batch, ambiguous swap timeout and rollback before rollout.

See [Swap indexes API](https://www.meilisearch.com/docs/reference/api/indexes/swap-indexes)
and [Zero-downtime index deployment](https://www.meilisearch.com/blog/zero-downtime-index-deployment).

## Related SDK proposals

Prioritize atomic rebuilds, then webhooks. Snapshots and dumps are useful
administrative operations for deployments that need backups or migrations. None of these APIs are implemented.

### Webhooks

Let operators manage task notification endpoints with `Meili.Webhook.list/0`,
`get/1`, `create/1`, `update/2` and `delete/1`, plus bang variants. Verify the
target server version supports endpoint management before implementing this API.

```elixir
Meili.Webhook.create!(%{url: "https://example.com/webhooks/meili"})
```

An application receiver could authenticate deliveries, handle batches of
completed tasks and deduplicate by instance and task UID. Track successful,
failed and canceled tasks for ingestion monitoring and alerts. Keep task lookup
and polling available for missed notifications. Never automatically resubmit a
swap based on a missing or duplicated notification.

### Snapshots and dumps

```elixir
Meili.create_snapshot!() |> Meili.await!()
Meili.create_dump!() |> Meili.await!()
```

- **Snapshots** capture the built database for fast disaster recovery with the
  same Meilisearch version.
- **Dumps** export data and settings for migration between environments or
  compatible versions. Import rebuilds the indexes.

Both operations cover the server instance. The proposed SDK calls request
creation and await the server task. Operators still need to secure the files,
manage retention and test restoration. Keeping an old index after a swap only
helps with short-term rollback while that instance remains available.

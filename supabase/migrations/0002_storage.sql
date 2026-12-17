-- Private bucket for bill photos and PDFs. Path: <user id>/<file name>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('bills', 'bills', false, 8388608, array['image/jpeg','image/png','image/webp','application/pdf']);

create policy own_bills on storage.objects for all to authenticated
  using (bucket_id = 'bills' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'bills' and (storage.foldername(name))[1] = auth.uid()::text);

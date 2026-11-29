defmodule Atlas.Control.TilesDownloaderTest do
  use ExUnit.Case, async: false

  alias Atlas.Control.TilesDownloader

  defp start_downloader(opts) do
    defaults = [dest_dir: "/tmp/atlas-tiles-test", on_success: fn _url, _dest -> :ok end]
    start_supervised!({TilesDownloader, Keyword.merge(defaults, opts)})
  end

  test "download/1 returns immediately and streams progress to done" do
    test_pid = self()

    downloader = fn url, dest, progress_fun ->
      send(test_pid, {:download_called, url, dest})
      progress_fun.(50, 100)
      progress_fun.(100, 100)
      {:ok, dest}
    end

    start_downloader(downloader: downloader)
    Phoenix.PubSub.subscribe(Atlas.PubSub, TilesDownloader.topic())

    assert {:ok, job_id, dest} =
             TilesDownloader.download("https://example.com/path/tiles.pmtiles")

    assert String.ends_with?(dest, "tiles.pmtiles")

    assert_receive {:start, ^job_id, "https://example.com/path/tiles.pmtiles", ^dest}, 1_000
    assert_receive {:progress, ^job_id, 0.5}, 1_000
    assert_receive {:done, ^job_id, ^dest}, 1_000

    assert %{status: :done, dest: ^dest} = TilesDownloader.status()
  end

  test "second download while one runs returns busy" do
    test_pid = self()

    downloader = fn _url, dest, _progress ->
      send(test_pid, {:started, self()})

      receive do
        :proceed -> :ok
      after
        2_000 -> :ok
      end

      {:ok, dest}
    end

    start_downloader(downloader: downloader)
    Phoenix.PubSub.subscribe(Atlas.PubSub, TilesDownloader.topic())

    assert {:ok, _job_id, _dest} = TilesDownloader.download("https://example.com/a.pmtiles")
    assert_receive {:started, dl_pid}, 1_000

    assert {:error, :busy} = TilesDownloader.download("https://example.com/b.pmtiles")
    assert %{status: :running} = TilesDownloader.status()

    send(dl_pid, :proceed)
    assert_receive {:done, _, _}, 2_000
  end

  test "downloader error is broadcast and kept in status" do
    start_downloader(downloader: fn _url, _dest, _progress -> {:error, {:http_status, 503}} end)
    Phoenix.PubSub.subscribe(Atlas.PubSub, TilesDownloader.topic())

    assert {:ok, job_id, _dest} = TilesDownloader.download("https://example.com/x.pmtiles")

    assert_receive {:error, ^job_id, reason}, 1_000
    assert reason =~ "503"

    assert %{status: :error, reason: kept} = TilesDownloader.status()
    assert kept =~ "503"
  end

  test "on_success callback runs after a completed download" do
    test_pid = self()

    start_downloader(
      downloader: fn _url, dest, _progress -> {:ok, dest} end,
      on_success: fn url, dest -> send(test_pid, {:succeeded, url, dest}) end
    )

    assert {:ok, _job_id, dest} = TilesDownloader.download("https://example.com/ok.pmtiles")
    assert_receive {:succeeded, "https://example.com/ok.pmtiles", ^dest}, 1_000
  end

  test "public_url/1 maps a dest path to the Caddy-served /tiles route" do
    assert TilesDownloader.public_url("/work/data/tiles/basemap.pmtiles") ==
             "/tiles/basemap.pmtiles"
  end

  test "cancel stops a running task, removes only its partial file, and permits another download" do
    test_pid = self()
    dir = Path.join(System.tmp_dir!(), "atlas-cancel-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    finished = Path.join(dir, "finished.pmtiles")
    File.write!(finished, "complete")

    downloader = fn _url, dest, _progress ->
      File.write!(dest <> ".partial", "incomplete")
      send(test_pid, :download_started)

      receive do
        :continue -> {:ok, dest}
      end
    end

    start_downloader(
      dest_dir: dir,
      downloader: downloader,
      on_success: fn _url, _dest -> send(test_pid, :activated) end
    )

    Phoenix.PubSub.subscribe(Atlas.PubSub, TilesDownloader.topic())

    assert {:ok, job_id, dest} =
             TilesDownloader.download("https://example.com/unfinished.pmtiles")

    assert_receive :download_started
    assert {:ok, ^job_id} = TilesDownloader.cancel()
    assert_receive {:cancelled, ^job_id}
    refute File.exists?(dest <> ".partial")
    refute File.exists?(dest)
    assert File.read!(finished) == "complete"
    refute_receive :activated
    assert %{status: :cancelled, job_id: ^job_id} = TilesDownloader.status()
    assert {:error, :idle} = TilesDownloader.cancel()
  end

  test "a download that finishes after Cancel is reported cancelled and not activated" do
    test_pid = self()

    downloader = fn _url, dest, _progress ->
      send(test_pid, {:download_started, self()})

      receive do
        :continue -> {:ok, dest}
      end
    end

    start_downloader(
      downloader: downloader,
      on_success: fn _url, _dest -> send(test_pid, :activated) end
    )

    Phoenix.PubSub.subscribe(Atlas.PubSub, TilesDownloader.topic())
    server = Process.whereis(TilesDownloader)

    assert {:ok, job_id, _dest} = TilesDownloader.download("https://example.com/late.pmtiles")
    assert_receive {:download_started, task_pid}
    task_ref = Process.monitor(task_pid)

    # Queue the cancel ahead of the download's result.
    :sys.suspend(server)
    cancel = Task.async(fn -> TilesDownloader.cancel() end)
    wait_until(fn -> Process.info(server, :message_queue_len) == {:message_queue_len, 1} end)
    send(task_pid, :continue)
    assert_receive {:DOWN, ^task_ref, :process, _, :normal}
    :sys.resume(server)

    assert {:ok, ^job_id} = Task.await(cancel)
    assert_receive {:cancelled, ^job_id}
    refute_receive :activated
    assert %{status: :cancelled, job_id: ^job_id} = TilesDownloader.status()
  end

  test "public_url and local_archives escape reserved characters in file names" do
    dir = Path.join(System.tmp_dir!(), "atlas-names-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "berlin #2 ü.pmtiles"), "complete")

    url = "/tiles/berlin%20%232%20%C3%BC.pmtiles"
    assert TilesDownloader.public_url(Path.join(dir, "berlin #2 ü.pmtiles")) == url
    assert TilesDownloader.local_archives(dir) == [%{name: "berlin #2 ü.pmtiles", url: url}]
  end

  test "local_archives lists completed PMTiles files, not partial downloads" do
    dir = Path.join(System.tmp_dir!(), "atlas-local-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "20261030.pmtiles"), "complete")
    File.write!(Path.join(dir, "20261029.pmtiles.partial"), "incomplete")

    assert TilesDownloader.local_archives(dir) == [
             %{name: "20261030.pmtiles", url: "/tiles/20261030.pmtiles"}
           ]
  end

  test "lifecycle is visible in the app log (docker logs)" do
    import ExUnit.CaptureLog

    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)

    log =
      capture_log(fn ->
        start_downloader(downloader: fn _url, dest, _progress -> {:ok, dest} end)
        {:ok, _job, _dest} = TilesDownloader.download("https://example.com/pack.pmtiles")
        Process.sleep(100)
      end)

    assert log =~ "tiles download started"
    assert log =~ "https://example.com/pack.pmtiles"
    assert log =~ "tiles download finished"
  end

  test "failures are visible in the app log" do
    import ExUnit.CaptureLog

    log =
      capture_log(fn ->
        start_downloader(
          downloader: fn _url, _dest, _progress -> {:error, {:http_status, 503}} end
        )

        {:ok, _job, _dest} = TilesDownloader.download("https://example.com/pack.pmtiles")
        Process.sleep(100)
      end)

    assert log =~ "tiles download failed"
    assert log =~ "503"
  end

  defp wait_until(fun, attempts \\ 100) do
    cond do
      fun.() ->
        :ok

      attempts == 0 ->
        flunk("condition not met")

      true ->
        Process.sleep(10)
        wait_until(fun, attempts - 1)
    end
  end
end

defmodule SharedRoutines.LinksFixtures do
  @moduledoc "Test fixtures for the Links context."

  alias SharedRoutines.Accounts.Scope
  alias SharedRoutines.Links
  alias SharedRoutines.Links.Link
  alias SharedRoutines.Tasks.Task

  @doc "A link in the scope's household."
  def link_fixture(%Scope{} = scope, attrs \\ %{}) do
    {:ok, link} = Links.create_link(scope, Enum.into(attrs, %{"label" => "Kitchen"}))
    link
  end

  @doc "Binds `task` to `link`."
  def bind_fixture(%Scope{} = scope, %Link{} = link, %Task{} = task) do
    {:ok, link_task} = Links.bind_task(scope, link, task.id)
    link_task
  end
end

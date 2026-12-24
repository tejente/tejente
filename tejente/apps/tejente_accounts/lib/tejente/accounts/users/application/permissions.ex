defmodule Tejente.Accounts.Users.Application.Permissions do
  @moduledoc """
  Permissions checked by the user use cases. `create_temporary` and `reset_password` are what a network
  admin acts with, for people of their own network (the web gives them to an actor after checking the
  membership flag). Nobody resets an account outside their own network (AUTH14, AUTH15, AUTH22).
  """
  use Tejente.Shared.Permissions,
    public:
      ~w(accounts.user.manage_roles accounts.user.find accounts.user.create_temporary accounts.user.reset_password),
    internal:
      ~w(accounts.user.read_email accounts.user.read_login_info accounts.user.check_platform
         accounts.user.delete)
end

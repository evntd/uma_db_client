# grpc 0.11 needs this supervisor running before `GRPC.Stub.connect/2`. Only the
# integration tests connect, but starting it here keeps their setup simple.
{:ok, _} = DynamicSupervisor.start_link(name: GRPC.Client.Supervisor, strategy: :one_for_one)

ExUnit.start()

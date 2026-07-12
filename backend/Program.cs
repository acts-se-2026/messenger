using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using System.Collections.Generic;
using System.Linq;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();


var items = new List<Item>
{
    new Item(1, "Laptop"),
    new Item(2, "Smartphone")
};


app.MapGet("/api/items", () => Results.Ok(items));


app.MapGet("/api/items/{id:int}", (int id) =>
{
    var item = items.FirstOrDefault(i => i.Id == id);
    return item is not null ? Results.Ok(item) : Results.NotFound($"Item {id} not found.");
});


app.MapPost("/api/items", (Item newItem) =>
{
    if (items.Any(i => i.Id == newItem.Id))
    {
        return Results.BadRequest($"Item with ID {newItem.Id} already exists.");
    }
    items.Add(newItem);
    return Results.Created($"/api/items/{newItem.Id}", newItem);
});

app.MapPut("/api/items/{id:int}", (int id, Item updatedItem) =>
{
    var existingItem = items.FirstOrDefault(i => i.Id == id);
    if (existingItem is null) return Results.NotFound($"Item {id} not found.");

    existingItem.Name = updatedItem.Name;
    return Results.Ok(existingItem);
});


app.MapDelete("/api/items/{id:int}", (int id) =>
{
    var item = items.FirstOrDefault(i => i.Id == id);
    if (item is null) return Results.NotFound($"Item {id} not found.");

    items.Remove(item);
    return Results.NoContent(); 
});

app.Run();